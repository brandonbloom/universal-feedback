import Foundation
import SwiftUI
import UFB
import WebKit

enum Household {
    static let name = "Fulbloom household"
    static let origin = URL(string: "https://feedback.fulbloom.com")!
    static let login = origin.appending(path: ".well-known/ufb.json")
    static let accessHost = "fulbloom.cloudflareaccess.com"

    static func matches(_ url: URL?, host: String = "feedback.fulbloom.com") -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https" && url.host()?.lowercased() == host &&
            (url.port == nil || url.port == 443) && url.user == nil && url.password == nil
    }

    static func allowsNavigation(_ url: URL?) -> Bool {
        matches(url) || matches(url, host: accessHost)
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
    private enum Proof { case cookie(String), device(String) }
    let sessionID = UUID()
    private let proof: Proof
    private let expiry: Date?
    var expired: Bool { expires(within: 0) }
    var onDevice: Bool { if case .device = proof { true } else { false } }

    func expires(within seconds: TimeInterval) -> Bool {
        expiry.map { $0 <= Date().addingTimeInterval(seconds) } ?? false
    }

    // Letters, digits, "-", "." and "_" can’t add anything to a header.
    private static func plain(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
            (97...122).contains($0) || [45, 46, 95].contains($0) }
    }

    init?(cookie: HTTPCookie) {
        guard cookie.name == "CF_Authorization", let host = Household.origin.host,
              cookie.domain == host || cookie.domain == "." + host,
              cookie.isSecure, cookie.path == "/", Self.plain(cookie.value) else { return nil }
        proof = .cookie(cookie.value)
        expiry = cookie.expiresDate
        if expired { return nil }
    }

    init?(deviceToken: String, seconds: TimeInterval) {
        guard Self.plain(deviceToken), seconds > 0 else { return nil }
        proof = .device(deviceToken)
        expiry = Date().addingTimeInterval(seconds)
    }

    func authorized(_ request: URLRequest) throws -> URLRequest {
        guard Household.matches(request.url), let url = request.url,
              url.path == Household.login.path || url.path == "/feedback" || url.path.hasPrefix("/reports/")
        else { throw Issue.endpoint }
        guard !expired else { throw Issue.signedOut }
        var result = request
        switch proof {
        case .cookie(let token):
            result.setValue("CF_Authorization=" + token, forHTTPHeaderField: "Cookie")
        case .device(let token):
            // Devices use the same addresses, in a part of the tracker that needs no sign-in.
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { throw Issue.endpoint }
            parts.percentEncodedPath = "/device" + parts.percentEncodedPath
            result.url = parts.url
            result.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        return result
    }

    /// Ask for the page that links this device to an account.
    func link(using connection: Connection = .direct) async throws -> URL {
        struct Answer: Decodable { let url: URL }
        guard case .device(let token) = proof else { throw Issue.unconfirmed }
        var request = URLRequest(url: DeviceAccess.address("link"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await connection.perform(request)
        guard response.statusCode == 200, let url = try? JSONDecoder().decode(Answer.self, from: data).url,
              Household.matches(url), url.path == "/link" else { throw Issue.unconfirmed }
        return url
    }

    func connection(progress: (@Sendable (Int, Int) -> Void)? = nil) -> Connection {
        let direct = Connection.direct(progress: progress)
        return Connection { try await direct.perform(authorized($0)) }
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
    private var opening: Task<HouseholdAccount, Error>?
    /// The person went to the browser to link this device.
    private(set) var linking = false
    var signedIn: Bool { account?.access.expired == false }
    var usesDevice: Bool { device != nil }
    var needsSignIn: Bool { !signedIn && device == nil }

    init(device: DeviceAccess? = AppAttest.system.map { DeviceAccess(attest: $0) }) { self.device = device }

    func signOut() { account = nil }

    /// Be ready to send. Confirms the device if nobody signed in.
    func connect(renewing: Bool = false) async throws {
        if let account, !account.access.expires(within: 300), !(renewing && account.access.onDevice) { return }
        guard let device else {
            if signedIn { return }
            throw Issue.signedOut
        }
        // Two keys for one device would split its reports.
        let task = opening ?? Task { try await device.open() }
        opening = task
        defer { opening = nil }
        do { account = try await task.value }
        catch {
            if DeviceAccess.isFinal(error) {
                self.device = nil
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

    func verify(_ candidate: HouseholdAccess) async throws {
        let (_, response) = try await candidate.connection().perform(URLRequest(url: Household.login))
        guard response.statusCode == 200, let reporter = response.value(forHTTPHeaderField: "X-UFB-Reporter"),
              Household.validReporter(reporter) else { throw Issue.signedOut }
        try Task.checkCancellation()
        account = HouseholdAccount(access: candidate, reporter: reporter)
    }
}

// Keep login pages and cookies out of Safari and the custom destination transport.
struct HouseholdLogin: UIViewRepresentable {
    let completion: (HouseholdAccess?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        var request = URLRequest(url: Household.login)
        request.setValue("text/html, application/json", forHTTPHeaderField: "Accept")
        web.load(request)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        coordinator.completion = nil
        web.navigationDelegate = nil
        web.stopLoading()
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var completion: ((HouseholdAccess?) -> Void)?
        init(completion: @escaping (HouseholdAccess?) -> Void) { self.completion = completion }

        private func finish(_ credential: HouseholdAccess?) {
            completion?(credential)
            completion = nil
        }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame == true else { return .cancel }
            guard Household.allowsNavigation(action.request.url) else {
                finish(nil)
                return .cancel
            }
            return .allow
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            guard Household.matches(web.url), web.url?.path == Household.login.path else { return }
            Task {
                let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
                finish(cookies.compactMap(HouseholdAccess.init(cookie:)).first)
            }
        }

        func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            finish(nil)
        }

        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { finish(nil) }
        }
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

    func needsReply(using connection: Connection, reporter: String) async throws -> Bool {
        guard self.reporter == reporter else { throw Issue.account }
        let address = Household.origin.appending(path: "reports/\(id.uuidString.lowercased())")
        return try await connection.report(address).needsReply ?? false
    }
}

struct ReplyBadge: View {
    let report: HouseholdReport
    let session: HouseholdSession
    var showFailure = false
    @Environment(\.scenePhase) private var phase
    @State private var waiting = false
    @State private var failed = false

    var body: some View {
        let active = phase == .active && session.signedIn && session.account?.owns(report.reporter) == true
        VStack(alignment: .leading) {
            if active && waiting {
                Label("A question needs your reply", systemImage: "bubble.left.fill")
                    .font(.subheadline.weight(.semibold))
            } else if active && failed && showFailure {
                Text("Couldn’t check for questions. Open the tracker to check directly.")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: active ? report : nil) {
            waiting = false
            failed = false
            guard active, let account = session.account else { return }
            do {
                let result = try await report.needsReply(using: account.access.connection(), reporter: report.reporter)
                if !Task.isCancelled, session.account?.access.sessionID == account.access.sessionID { waiting = result }
            } catch {
                guard !Task.isCancelled, session.account?.access.sessionID == account.access.sessionID else { return }
                if Household.isLoginFailure(error) {
                    session.signOut()
                } else {
                    failed = true
                }
            }
        }
    }
}
