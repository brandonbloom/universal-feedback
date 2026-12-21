import Foundation
import SwiftUI
import UFB
import WebKit

enum Household {
    static let origin = URL(string: "https://feedback.fulbloom.com")!
    static let login = origin.appending(path: "ufb")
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

    static func isLoginFailure(_ code: Int) -> Bool {
        (300...399).contains(code) || code == 401 || code == 403
    }
}

struct HouseholdTransport: Transport {
    private let token: String
    private let expiry: Date?
    var expired: Bool { expiry.map { $0 <= Date() } ?? false }

    init?(cookie: HTTPCookie) {
        guard cookie.name == "CF_Authorization", let host = Household.origin.host,
              cookie.domain == host || cookie.domain == "." + host,
              cookie.isSecure, cookie.path == "/", !cookie.value.isEmpty,
              cookie.value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || [45, 46, 95].contains($0) }) else { return nil }
        token = cookie.value
        expiry = cookie.expiresDate
        if expired { return nil }
    }

    func authorized(_ request: URLRequest) throws -> URLRequest {
        guard Household.matches(request.url), let path = request.url?.path,
              path == "/ufb" || path == "/ufb/submissions" || path.hasPrefix("/ufb/submissions/") else { throw Issue.endpoint }
        guard !expired else { throw FeedbackError.response(401) }
        var result = request
        result.setValue("CF_Authorization=" + token, forHTTPHeaderField: "Cookie")
        return result
    }

    func perform(_ request: URLRequest) async throws -> Data {
        try await DirectTransport().perform(authorized(request))
    }
}

@MainActor @Observable final class HouseholdSession {
    private(set) var account: (transport: HouseholdTransport, reporter: String)?
    var signedIn: Bool { account?.transport.expired == false }

    func signOut() { account = nil }

    func verify(_ candidate: HouseholdTransport) async throws {
        let request = try candidate.authorized(URLRequest(url: Household.login))
        let (data, response) = try await DirectTransport().response(request)
        let caps = try JSONDecoder().decode(Capabilities.self, from: data)
        guard caps.ufb == Wire.version,
              let reporter = response.value(forHTTPHeaderField: "X-UFB-Reporter"),
              Household.validReporter(reporter) else { throw FeedbackError.invalid }
        try Task.checkCancellation()
        account = (candidate, reporter)
    }
}

// Keep login pages and cookies out of Safari and the custom destination transport.
struct HouseholdLogin: UIViewRepresentable {
    let completion: (HouseholdTransport?) -> Void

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
        var completion: ((HouseholdTransport?) -> Void)?
        init(completion: @escaping (HouseholdTransport?) -> Void) { self.completion = completion }

        private func finish(_ credential: HouseholdTransport?) {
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
                finish(cookies.compactMap(HouseholdTransport.init(cookie:)).first)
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
