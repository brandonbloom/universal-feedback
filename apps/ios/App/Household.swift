import Foundation
import SwiftUI
import UFB

enum Household {
    static let name = "Fulbloom household"
    static let origin = URL(string: "https://feedback.fulbloom.com")!
    static let login = origin.appending(path: ".well-known/ufb.json")
    /// For a device that Apple can’t confirm. The person signs in, and the sign-in covers the whole tracker.
    static let identity = Identity(required: true, why: "The household tracker is private.", resource: origin.appending(path: "/"))

    /// A device sends to its own part of the tracker, and a person to another. Reports end up together.
    static func sameInbox(_ one: URL?, _ other: URL) -> Bool {
        func path(_ url: URL) -> String { url.path.replacingOccurrences(of: "^/device/", with: "/", options: .regularExpression) }
        guard let one else { return false }
        return one == other || matches(one) && matches(other) && path(one) == path(other)
    }

    static func matches(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https" && url.host()?.lowercased() == origin.host() &&
            (url.port == nil || url.port == 443) && url.user == nil && url.password == nil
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

/// A sign-in or a confirmed device, which goes only to the household’s own tracker.
struct HouseholdAccess: Sendable {
    private enum Proof { case account(SignIn), device(String, ends: Date) }
    let sessionID = UUID()
    private let proof: Proof
    var expired: Bool { expires(within: 0) }
    var onDevice: Bool { if case .device = proof { true } else { false } }
    /// Devices have a part of the tracker to themselves, because the rest asks for a sign-in first.
    var base: URL { onDevice ? DeviceAccess.address("") : Household.origin }

    func expires(within seconds: TimeInterval) -> Bool {
        switch proof {
        case .account(let signIn): signIn.expires(within: seconds)
        case .device(_, let ends): ends <= Date().addingTimeInterval(seconds)
        }
    }

    init?(signIn: SignIn) {
        guard signIn.covers(Household.login), !signIn.expires(within: 0) else { return nil }
        proof = .account(signIn)
    }

    init?(deviceToken: String, seconds: TimeInterval) {
        // Letters, digits, "-", "." and "_" can’t add anything to a header.
        guard !deviceToken.isEmpty, seconds > 0, deviceToken.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }) else { return nil }
        proof = .device(deviceToken, ends: Date().addingTimeInterval(seconds))
    }

    func authorized(_ request: URLRequest) throws -> URLRequest {
        guard Household.matches(request.url), let path = request.url?.path, case let start = base.path,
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

    /// Read what the tracker says about itself.
    func site(using connection: Connection? = nil) async throws -> Site {
        let connection = connection ?? self.connection()
        // `find` asks at the top of a site. A device has its own copy.
        let described = Connection { request in
            var request = request
            if onDevice, request.url?.absoluteString == Household.login.absoluteString { request.url = base.appending(path: ".well-known/ufb.json") }
            return try await connection.perform(request)
        }
        return try await Site.find(Household.origin.absoluteString, using: described)
    }

    /// Ask for the page that links this device to an account.
    func link(using connection: Connection = .direct) async throws -> URL {
        struct Answer: Decodable { let url: URL }
        guard case .device(let token, _) = proof else { throw Issue.unconfirmed }
        var request = URLRequest(url: DeviceAccess.address("link"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await connection.perform(request)
        guard response.statusCode == 200, let url = try? JSONDecoder().decode(Answer.self, from: data).url,
              Household.matches(url), url.path == "/link" else { throw Issue.unconfirmed }
        return url
    }

    func connection(progress: (@Sendable (Int, Int) -> Void)? = nil) -> Connection {
        var direct = Connection.direct(progress: progress)
        if case .account(let signIn) = proof { direct = direct.signedIn(signIn) }
        return Connection { [direct] in try await direct.perform(authorized($0)) }
    }
}

struct HouseholdAccount: Sendable {
    let access: HouseholdAccess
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

@MainActor @Observable final class HouseholdSession {
    private(set) var account: HouseholdAccount?
    /// Nil once this device can’t be confirmed, so the person has to sign in.
    private var device: DeviceAccess?
    private let signIns: SignIns
    private var opening: Task<HouseholdAccount, Error>?
    /// The person went to the browser to link this device.
    private(set) var linking = false
    /// Reports with a question that nobody has answered yet.
    var waiting = Set<UUID>()
    func awaitsReply(_ entry: Entry) -> Bool { entry.tracked.map { waiting.contains($0.id) } ?? false }
    var signedIn: Bool { account?.access.expired == false }
    var usesDevice: Bool { device != nil }
    private var saved: SignIn? { signIns.find(for: Household.login) }
    var needsSignIn: Bool { !signedIn && device == nil && saved == nil }

    init(device: DeviceAccess? = AppAttest.system.map { DeviceAccess(attest: $0) }, signIns: SignIns? = nil) {
        self.device = device
        self.signIns = signIns ?? .shared
    }

    static var app: HouseholdSession {
        #if DEBUG
        if Samples.requested {
            let session = HouseholdSession(device: nil)
            session.waiting = [Samples.asked.frozen!.id]
            return session
        }
        #endif
        return HouseholdSession()
    }

    /// What the tracker will learn about who sent a report.
    var sender: Sender.Known? {
        let person = account.map { !$0.access.onDevice || $0.person != nil }
            ?? device.map { $0.store.bool(forKey: DeviceAccess.linkedName) } ?? (saved != nil)
        if person { return Sender.Known(name: saved?.person ?? "Your Fulbloom account", icon: Sender.account) }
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
        guard let access = HouseholdAccess(signIn: signIn) else { throw Issue.signedOut }
        let (_, response) = try await access.connection().perform(URLRequest(url: Household.login))
        guard response.statusCode == 200, let reporter = response.value(forHTTPHeaderField: "X-UFB-Reporter"),
              Household.validReporter(reporter) else { throw Issue.signedOut }
        try Task.checkCancellation()
        account = HouseholdAccount(access: access, reporter: reporter)
    }
}

// The submitted ID can differ from the library key after editing an exported draft.
struct HouseholdReport: Equatable {
    let id: UUID
    let reporter: String

    init?(_ report: Report) {
        guard report.delivered, report.receipt != nil, Household.matches(try? report.origin()),
              let reporter = report.householdReporter, Household.validReporter(reporter),
              let id = report.frozen?.id else { return nil }
        self.id = id
        self.reporter = reporter
    }

    var tracker: URL {
        Household.origin.appending(path: "tracker/\(id.uuidString.lowercased())")
    }

    func needsReply(using connection: Connection, base: URL = Household.origin, reporter: String) async throws -> Bool {
        guard self.reporter == reporter else { throw Issue.account }
        let address = base.appending(path: "reports/\(id.uuidString.lowercased())")
        return try await connection.report(address).needsReply ?? false
    }
}

struct ReplyBadge: View {
    let report: HouseholdReport
    let session: HouseholdSession
    var showFailure = false
    /// The list has a section that says so instead.
    var showLabel = true
    @Environment(\.scenePhase) private var phase
    @State private var failed = false

    var body: some View {
        let active = phase == .active && session.signedIn && session.account?.owns(report.reporter) == true
        VStack(alignment: .leading) {
            if showLabel, session.waiting.contains(report.id) {
                Label("Needs your reply", systemImage: "bubble.left.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
            } else if active && failed && showFailure {
                Text("Couldn’t check for questions. Open the tracker to check directly.")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: active ? report : nil) {
            failed = false
            guard active, let account = session.account else { return }
            do {
                let result = try await report.needsReply(using: account.access.connection(), base: account.access.base, reporter: report.reporter)
                if !Task.isCancelled, session.account?.access.sessionID == account.access.sessionID {
                    if result { session.waiting.insert(report.id) } else { session.waiting.remove(report.id) }
                }
            } catch {
                guard !Task.isCancelled, session.account?.access.sessionID == account.access.sessionID else { return }
                if Household.isLoginFailure(error) {
                    session.reset()
                } else {
                    failed = true
                }
            }
        }
    }
}
