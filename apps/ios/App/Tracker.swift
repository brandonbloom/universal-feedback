import Foundation
import os
import SwiftUI
@_spi(Apps) import UFB
@_spi(Apps) import UFBUI

/// A private tracker that knows this device, so nobody has to sign in.
///
/// Its address for people asks for a login first. A part of it, by convention `/device/`, takes proof from a device instead.
public struct Tracker: Codable, Equatable, Sendable {
    /// What people call it. Nil shows the host.
    let name: String?
    let origin: URL
    /// The part for devices, which ends in a slash.
    let device: URL
    private let readers: String?
    /// Where this app keeps the name of its key, and whether the tracker last said that the device belongs to an account.
    let keyName, linkedName: String

    /// A private tracker built into your app.
    /// - Parameters:
    ///   - name: What people call it.
    ///   - address: Its web address, without a path.
    public init(name: String, address: URL) { self.init(name: name, origin: address, visibility: .private) }

    init(name: String? = nil, origin: URL, visibility: Site.Visibility?, keyName: String? = nil, linkedName: String? = nil) {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = origin.host()?.lowercased()
        parts.port = origin.port == 443 ? nil : origin.port
        let address = parts.url ?? origin
        self.name = name
        self.origin = address
        device = address.appending(path: "device/")
        readers = visibility?.rawValue
        // A receiver must never see the key that another one knows.
        self.keyName = keyName ?? "trackerKey " + address.absoluteString
        self.linkedName = linkedName ?? "trackerLinked " + address.absoluteString
    }

    /// Ask a site what it takes. If a login hides the answer, its part for devices may still say.
    static func lookUp(_ origin: URL, using connection: Connection) async throws -> Site {
        do { return try await Site.find(origin.absoluteString, using: connection) }
        catch let refusal as RefusedReport where isLoginStatus(refusal.status) && origin.scheme == "https" {
            let tracker = Tracker(origin: origin, visibility: nil)
            guard let site = try? await Site.find(in: tracker.device, using: connection),
                  site.identity?.appAttest == tracker.device else { throw refusal }
            Trackers.add(Tracker(origin: origin, visibility: site.visibility))
            return site
        }
    }

    var title: String { name ?? (origin.host() ?? "") + (origin.port.map { ":\($0)" } ?? "") }
    var visibility: Site.Visibility? { readers.flatMap(Site.Visibility.init) }
    var login: URL { origin.appending(path: ".well-known/ufb.json") }
    /// For a device that Apple can’t confirm. The person signs in, and the sign-in covers the whole tracker.
    var identity: Identity { Identity(required: true, resource: origin.appending(path: "/")) }

    /// A device sends to its own part of the tracker, and a person to another. Reports end up together.
    func sameInbox(_ one: URL?, _ other: URL) -> Bool {
        let start = device.path + "/"
        func path(_ url: URL) -> String { url.path.hasPrefix(start) ? String(url.path.dropFirst(start.count - 1)) : url.path }
        guard let one else { return false }
        return one == other || matches(one) && matches(other) && path(one) == path(other)
    }

    func matches(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https" && url.host()?.lowercased() == origin.host() &&
            (url.port ?? 443) == (origin.port ?? 443) && url.user == nil && url.password == nil
    }

    static func validReporter(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    // An expired sign-in answers with a redirect to the sign-in page.
    static func isLoginFailure(_ error: Error) -> Bool {
        if case Issue.signedOut = error { return true }
        guard let status = (error as? RefusedReport)?.status else { return false }
        return isLoginStatus(status)
    }

    static func isLoginStatus(_ status: Int) -> Bool {
        (300...399).contains(status) || status == 401 || status == 403
    }
}

/// The private trackers that this app knows.
enum Trackers {
    private struct State {
        var all: [Tracker]
        var only: Tracker?
    }

    private static let savedName = "trackers", usualName = "usualTracker"
    private static let state = OSAllocatedUnfairLock(initialState: State(all: saved()))

    private static func saved() -> [Tracker] {
        #if DEBUG
        if Samples.requested { return [Samples.tracker] }
        #endif
        return UserDefaults.standard.data(forKey: savedName).flatMap { try? JSONDecoder().decode([Tracker].self, from: $0) } ?? []
    }

    /// Set in an app that sends to this tracker and nowhere else.
    static var only: Tracker? { state.withLock { $0.only } }

    static func find(_ url: URL?) -> Tracker? {
        guard let url else { return nil }
        return state.withLock { state in (state.only.map { [$0] } ?? state.all).first { $0.matches(url) } }
    }

    /// Remember a tracker. One that is known already keeps its key.
    static func add(_ tracker: Tracker) {
        let all: [Tracker]? = state.withLock { state in
            guard !state.all.contains(where: { $0.origin == tracker.origin }) else { return nil }
            state.all.append(tracker)
            return state.all
        }
        guard let all else { return }
        #if DEBUG
        if Samples.requested { return }
        #endif
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: savedName)
    }

    /// Know only these, until the app closes.
    static func use(_ trackers: [Tracker], only: Tracker? = nil) { state.withLock { $0 = State(all: trackers, only: only) } }

    /// Where new drafts go. A tracker stays the choice until the person picks something else.
    static var usual: Tracker? {
        get { only ?? find(UserDefaults.standard.string(forKey: usualName).flatMap(URL.init)) }
        set { UserDefaults.standard.set(newValue?.origin.absoluteString, forKey: usualName) }
    }

    /// Versions up to 0.2 knew one tracker. Keep its key, so this device stays the same one there.
    @MainActor static func adopt(from library: Library) -> Bool {
        let defaults = UserDefaults.standard, old = "householdDeviceKey"
        guard only == nil, defaults.string(forKey: old) != nil, state.withLock({ $0.all.allSatisfy { $0.keyName != old } }) else { return false }
        for entry in library.entries {
            guard let report = try? library.load(entry.id), report.householdReporter != nil, let origin = try? report.origin() else { continue }
            let tracker = Tracker(origin: origin, visibility: .private, keyName: old, linkedName: "householdDeviceLinked")
            add(tracker)
            if defaults.bool(forKey: "householdDestination") { usual = tracker }
            return true
        }
        return false
    }
}

/// A sign-in or a confirmed device, which goes only to its own tracker.
struct TrackerAccess: Sendable {
    private enum Proof { case account(SignIn), device(String, ends: Date) }
    let sessionID = UUID()
    let tracker: Tracker
    private let proof: Proof
    var expired: Bool { expires(within: 0) }
    var onDevice: Bool { if case .device = proof { true } else { false } }
    /// Devices have a part of the tracker to themselves, because the rest asks for a sign-in first.
    var base: URL { onDevice ? tracker.device : tracker.origin }

    func expires(within seconds: TimeInterval) -> Bool {
        switch proof {
        case .account(let signIn): signIn.expires(within: seconds)
        case .device(_, let ends): ends <= Date().addingTimeInterval(seconds)
        }
    }

    init?(_ tracker: Tracker, signIn: SignIn) {
        guard signIn.covers(tracker.login), !signIn.expires(within: 0) else { return nil }
        self.tracker = tracker
        proof = .account(signIn)
    }

    init?(_ tracker: Tracker, deviceToken: String, seconds: TimeInterval) {
        // Letters, digits, "-", "." and "_" can’t add anything to a header.
        guard !deviceToken.isEmpty, seconds > 0, deviceToken.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }) else { return nil }
        self.tracker = tracker
        proof = .device(deviceToken, ends: Date().addingTimeInterval(seconds))
    }

    func authorized(_ request: URLRequest) throws -> URLRequest {
        guard tracker.matches(request.url), let path = request.url?.path, case let start = base.path,
              ["/.well-known/ufb.json", "/feedback"].contains(where: { path == start + $0 }) || path.hasPrefix(start + "/reports/")
        else { throw Issue.endpoint }
        guard !expired else { throw Issue.signedOut }
        var result = request
        switch proof {
        case .account: break // Its connection adds the token.
        case .device(let token, _): result.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        return result
    }

    /// Read what the tracker says about itself. A device has its own copy.
    func site(using connection: Connection? = nil) async throws -> Site {
        let connection = connection ?? self.connection()
        return onDevice ? try await Site.find(in: base, using: connection)
            : try await Site.find(tracker.origin.absoluteString, using: connection)
    }

    /// Ask for the page that links this device to an account.
    func link(using connection: Connection = .direct) async throws -> URL {
        struct Answer: Decodable { let url: URL }
        guard case .device(let token, _) = proof else { throw Issue.unconfirmed }
        var request = URLRequest(url: tracker.device.appending(path: "link"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await connection.perform(request)
        guard response.statusCode == 200, let url = try? JSONDecoder().decode(Answer.self, from: data).url,
              tracker.matches(url), url.path == "/link" else { throw Issue.unconfirmed }
        return url
    }

    func connection(progress: (@Sendable (Int, Int) -> Void)? = nil) -> Connection {
        var direct = Connection.app(progress: progress)
        if case .account(let signIn) = proof { direct = direct.signedIn(signIn) }
        return Connection { [direct] in try await direct.perform(authorized($0)) }
    }
}

struct TrackerAccount: Sendable {
    let access: TrackerAccess
    let reporter: String
    /// Whose device this is, once someone has linked it to their account.
    var person: String?

    func owns(_ reporter: String?) -> Bool { reporter != nil && (reporter == self.reporter || reporter == person) }

    /// A report that was started before the device was linked keeps its name.
    func reporter(for report: Report) -> String {
        guard let started = report.householdReporter, owns(started) else { return reporter }
        return started
    }
}

@MainActor @Observable final class TrackerSession {
    private(set) var account: TrackerAccount?
    let tracker: Tracker
    /// Nil once this device can’t be confirmed, so the person has to sign in.
    private var device: DeviceAccess?
    private let signIns: SignIns
    private var opening: Task<TrackerAccount, Error>?
    /// The person went to the browser to link this device.
    private(set) var linking = false
    /// Reports with a question that nobody has answered yet.
    var waiting = Set<UUID>()
    var signedIn: Bool { account?.access.expired == false }
    var usesDevice: Bool { device != nil }
    private var saved: SignIn? { signIns.find(for: tracker.login) }
    var needsSignIn: Bool { !signedIn && device == nil && saved == nil }

    init(_ tracker: Tracker, device: DeviceAccess?, signIns: SignIns? = nil) {
        self.tracker = tracker
        self.device = device
        self.signIns = signIns ?? .shared
    }

    convenience init(_ tracker: Tracker) {
        #if DEBUG
        if Samples.requested {
            self.init(tracker, device: nil)
            waiting = [Samples.asked.frozen!.id]
            account = TrackerAccess(tracker, deviceToken: "sample", seconds: 86_400).map {
                TrackerAccount(access: $0, reporter: Samples.asked.householdReporter!, person: "sample")
            }
            return
        }
        #endif
        self.init(tracker, device: AppProof.Service.system.map { DeviceAccess(tracker, service: $0) })
    }

    /// What the tracker will learn about who sent a report.
    var sender: Sender.Known? {
        let person = account.map { !$0.access.onDevice || $0.person != nil } ?? device?.linked ?? (saved != nil)
        if person { return Sender.Known(name: saved?.person ?? "Your account", icon: Sender.account) }
        return device == nil ? nil : Sender.Known(name: "This device", icon: "iphone")
    }

    /// Stop using the current access. The next use asks for it again.
    func reset() { account = nil; waiting = [] }

    /// Be ready to send. Confirms the device if nobody signed in.
    func connect(renewing: Bool = false) async throws {
        if let account, !account.access.expires(within: 300), !(renewing && account.access.onDevice) { return }
        guard let device else {
            guard let saved else { throw Issue.signedOut }
            do { return try await verify(signIns.current(saved.id)) }
            catch SignInError.ended { throw Issue.signedOut }
        }
        // Two keys for one device would split its reports.
        let task = opening ?? Task { try await device.open() }
        opening = task
        defer { opening = nil }
        do { account = try await task.value }
        catch {
            if DeviceAccess.isFinal(error) {
                self.device = nil
                if saved != nil { return try await connect() }
                throw Issue.signedOut
            }
            throw error is URLError ? error : Issue.unconfirmed
        }
    }

    /// The page where the person says that this device is theirs.
    func linkAddress() async throws -> URL {
        try await connect()
        guard let access = account?.access else { throw Issue.signedOut }
        let url = try await access.link()
        linking = true
        return url
    }

    /// Check for the result of linking when the person comes back.
    func resume() async {
        try? await connect(renewing: linking)
        if account?.person != nil { linking = false }
    }

    /// Find out which account a sign-in is for.
    func verify(_ signIn: SignIn) async throws {
        guard let access = TrackerAccess(tracker, signIn: signIn) else { throw Issue.signedOut }
        let (_, response) = try await access.connection().perform(URLRequest(url: tracker.login))
        guard response.statusCode == 200, let reporter = response.value(forHTTPHeaderField: "X-UFB-Reporter"),
              Tracker.validReporter(reporter) else { throw Issue.signedOut }
        try Task.checkCancellation()
        account = TrackerAccount(access: access, reporter: reporter)
    }
}

/// One session for each tracker, while the app runs.
@MainActor final class TrackerSessions {
    private var open: [URL: TrackerSession] = [:]

    subscript(tracker: Tracker) -> TrackerSession {
        if let session = open[tracker.origin] { return session }
        let session = TrackerSession(tracker)
        open[tracker.origin] = session
        return session
    }

    func awaitsReply(_ entry: Entry) -> Bool { entry.tracked.map { self[$0.tracker].waiting.contains($0.id) } ?? false }

    /// Look at the trackers behind these reports.
    func resume(for entries: [Entry]) async {
        var seen = Set<URL>()
        for tracker in entries.compactMap(\.tracked?.tracker) where seen.insert(tracker.origin).inserted { await self[tracker].resume() }
    }

    /// Someone signed out somewhere.
    func signedOut() {
        for session in open.values where session.account?.access.onDevice == false { session.reset() }
    }
}

// The submitted ID can differ from the library key after editing an exported draft.
struct PrivateReport: Equatable {
    let id: UUID
    let reporter: String
    let tracker: Tracker

    init?(_ report: Report) {
        guard report.delivered, report.receipt != nil, let tracker = report.tracker,
              let reporter = report.householdReporter, Tracker.validReporter(reporter),
              let id = report.frozen?.id else { return nil }
        self.id = id
        self.reporter = reporter
        self.tracker = tracker
    }

    /// The report’s address for software, in the part of the tracker that this access can use.
    func address(in base: URL) -> URL { base.appending(path: "reports/\(id.uuidString.lowercased())") }

    func needsReply(using connection: Connection, base: URL? = nil, reporter: String) async throws -> Bool {
        guard self.reporter == reporter else { throw Issue.account }
        return try await connection.report(address(in: base ?? tracker.origin)).needsReply ?? false
    }
}

/// Checks whether a report in the list has a question. The list’s first section shows the ones that do.
struct QuestionCheck: ViewModifier {
    let report: PrivateReport?
    let session: TrackerSession?
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let active = phase == .active && session?.signedIn == true && session?.account?.owns(report?.reporter) == true
        content.task(id: active ? report : nil) {
            guard active, let report, let session, let account = session.account else { return }
            do {
                let result = try await report.needsReply(using: account.access.connection(), base: account.access.base, reporter: report.reporter)
                if !Task.isCancelled, session.account?.access.sessionID == account.access.sessionID {
                    if result { session.waiting.insert(report.id) } else { session.waiting.remove(report.id) }
                }
            } catch {
                guard !Task.isCancelled, session.account?.access.sessionID == account.access.sessionID else { return }
                if Tracker.isLoginFailure(error) { session.reset() }
            }
        }
    }
}
