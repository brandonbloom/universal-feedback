import XCTest
@testable import UFB
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private func url(_ text: String) -> URL { URL(string: text)! }

/// A receiver and its login service.
private actor Service {
    var pages: [String: (Int, String)]
    private(set) var requests = [URLRequest]()
    init(_ pages: [String: (Int, String)]) { self.pages = pages }

    func change(_ address: String, _ status: Int, _ body: String) { pages[address] = (status, body) }

    func answer(_ request: URLRequest) -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (status, body) = pages[request.url!.absoluteString.components(separatedBy: "?")[0]] ?? (404, "")
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    nonisolated var connection: Connection { Connection { await self.answer($0) } }

    /// The fields of the last request.
    var form: [String: String] {
        let text = String(decoding: requests.last?.httpBody ?? Data(), as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: text.components(separatedBy: "&").map { pair in
            let parts = pair.components(separatedBy: "=")
            return (parts[0], parts[1].removingPercentEncoding!)
        })
    }
}

private let resourcePage = "https://feedback.example.net/.well-known/oauth-protected-resource"
private let servicePage = "https://login.example.org/.well-known/oauth-authorization-server"
private let tokenPage = "https://login.example.org/token"

private func settings(_ change: [String: Any] = [:]) -> String {
    let settings: [String: Any] = [
        "issuer": "https://login.example.org", "authorization_endpoint": "https://login.example.org/authorize?tenant=1",
        "token_endpoint": tokenPage, "revocation_endpoint": "https://login.example.org/revoke",
        "code_challenge_methods_supported": ["S256"], "client_id_metadata_document_supported": true,
    ].merging(change) { $1 }
    return String(decoding: try! JSONSerialization.data(withJSONObject: settings), as: UTF8.self)
}

private func service(_ change: [String: Any] = [:]) -> Service {
    Service([
        resourcePage: (200, """
            {"resource": "https://feedback.example.net/", "authorization_servers": ["https://login.example.org"],
             "scopes_supported": ["read", "write"]}
            """),
        servicePage: (200, settings(change)),
        tokenPage: (200, #"{"access_token": "one", "token_type": "bearer", "expires_in": 60, "refresh_token": "again"}"#),
        "https://login.example.org/register": (201, #"{"client_id": "registered"}"#),
    ])
}

private let app = ClientApp(name: "Sample", address: url("https://app.example.com/app.json"),
                            redirect: url("com.example.app:/signed-in"))
private let send = url("https://feedback.example.net/feedback")

private func identity(_ json: String = #"{"resource": "https://feedback.example.net/"}"#) -> Identity {
    Identity(try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], send: send,
             from: url("https://example.net"))
}

/// The address a browser would return to, with some values changed.
private func returned(_ request: SignInRequest, _ change: [String: String?] = [:]) -> URL {
    let asked = URLComponents(url: request.page, resolvingAgainstBaseURL: true)!.queryItems!
    var values = ["code": "a+b/c", "state": asked.first { $0.name == "state" }!.value!]
    for (name, value) in change { values[name] = value }
    var parts = URLComponents(string: "com.example.app:/signed-in")!
    parts.queryItems = values.map { URLQueryItem(name: $0.key, value: $0.value) }
    return parts.url!
}

final class SignInTests: XCTestCase {
    private func signIn(_ service: Service) async throws -> SignIn {
        let login = try await LoginService.find(for: send, identity: identity(), using: service.connection)
        let request = try await login.start(as: app, using: service.connection)
        return try await request.finish(returned(request), using: service.connection)
    }

    private func refuses(_ expected: SignInError, _ action: () async throws -> some Any,
                         _ note: String = "", line: UInt = #line) async {
        do {
            _ = try await action()
            XCTFail("Accepted \(note)", line: line)
        } catch { XCTAssertEqual(error as? SignInError, expected, note, line: line) }
    }

    func testCoveredAddresses() {
        for (resource, address, expected) in [
            ("https://a.example/", "https://a.example/x/y", true), ("https://a.example", "https://A.example:443/", true),
            ("https://a.example/alice/", "https://a.example/alice", true),
            ("https://a.example/alice", "https://a.example/alice/x?q=1", true),
            ("https://a.example/alice", "https://a.example/alicex", false),
            ("https://a.example/alice/", "https://a.example/bob/", false),
            ("https://a.example/alice/", "https://a.example/alice/../bob", false),
            ("https://a.example/alice/", "https://a.example/alice/%2e%2E/bob", false),
            ("https://a.example/", "http://a.example/", false), ("https://a.example/", "https://a.example:444/", false),
            ("https://a.example/", "https://b.a.example/", false), ("https://a.example/", "https://a.example@b.example/", false),
        ] { XCTAssertEqual(covers(url(resource), url(address)), expected, "\(resource) \(address)") }
    }

    func testDescription() throws {
        let site = try Site(description: Data("""
            {"send": {"url": "https://feedback.example.net/feedback"}, "person": "ignored until signed in",
             "identity": {"required": true, "why": " Follow\\nit ", "resource": "https://feedback.example.net/",
              "site": "https://feedback.example.net/me",
              "device": {"other": {}, "apple-app-attest": {"url": "https://feedback.example.net/device/"}}}}
            """.utf8), from: url("https://example.net"))
        let found = try XCTUnwrap(site.identity)
        XCTAssertTrue(found.required)
        XCTAssertEqual(found.why, "Follow it")
        XCTAssertEqual(found.site?.path, "/me")
        XCTAssertEqual(found.appAttest?.path, "/device")
        XCTAssertFalse(identity("{}").required)
        // It has to cover the address for reports, and the person's page.
        XCTAssertNil(identity(#"{"resource": "https://other.example/"}"#).resource)
        XCTAssertNil(identity(#"{"resource": "/"}"#).resource)
        XCTAssertNil(identity(#"{"resource": "https://feedback.example.net/", "site": "https://example.net/me"}"#).site)
        XCTAssertNil(identity(#"{"site": "https://feedback.example.net/me"}"#).site)
    }

    func testSignIn() async throws {
        let service = service()
        let login = try await LoginService.find(for: send, identity: identity(), using: service.connection)
        XCTAssertEqual(login.host, "login.example.org")
        let request = try await login.start(as: app, using: service.connection)
        let asked = Dictionary(uniqueKeysWithValues: URLComponents(url: request.page, resolvingAgainstBaseURL: true)!
            .queryItems!.map { ($0.name, $0.value!) })
        XCTAssertEqual(asked["tenant"], "1")
        XCTAssertEqual(asked["client_id"], "https://app.example.com/app.json")
        XCTAssertEqual(asked["resource"], "https://feedback.example.net/")
        XCTAssertEqual(asked["scope"], "read write")
        XCTAssertEqual(asked["code_challenge_method"], "S256")
        XCTAssertEqual(request.returnScheme, "com.example.app")

        let signIn = try await request.finish(returned(request), using: service.connection)
        let form = await service.form
        XCTAssertEqual(form["code"], "a+b/c")
        XCTAssertEqual(form["redirect_uri"], "com.example.app:/signed-in")
        let hash = Data(sha256(Data(try XCTUnwrap(form["code_verifier"]).utf8))).base64EncodedString()
        XCTAssertEqual(asked["code_challenge"], hash.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: ""))
        XCTAssertFalse(signIn.expires(within: 0))
        XCTAssertTrue(signIn.expires(within: 61))
        XCTAssertEqual(try JSONDecoder().decode(SignIn.self, from: JSONEncoder().encode(signIn)), signIn)
        XCTAssertFalse("\(signIn) \(String(reflecting: signIn))".contains("one"))
    }

    func testPlannedAnswersOnly() async throws {
        let service = service(["authorization_response_iss_parameter_supported": true])
        let login = try await LoginService.find(for: send, identity: identity(), using: service.connection)
        let request = try await login.start(as: app, using: service.connection)
        let good: [String: String?] = ["iss": "https://login.example.org"]
        _ = try await request.finish(returned(request, good), using: service.connection)
        let before = await service.requests.count
        for change in [["state": "other"], ["state": nil], ["iss": "https://evil.example"], ["iss": nil],
                       ["code": nil], ["error": "access_denied"]] as [[String: String?]] {
            await refuses(.refused, { try await request.finish(returned(request, good.merging(change) { $1 }), using: service.connection) },
                          "\(change)")
        }
        let elsewhere = returned(request, good).absoluteString.replacingOccurrences(of: "signed-in", with: "other")
        await refuses(.refused) { try await request.finish(url(elsewhere), using: service.connection) }
        let after = await service.requests.count
        XCTAssertEqual(before, after)
    }

    func testUntrustedServices() async throws {
        for change in [["issuer": "https://other.example"], ["code_challenge_methods_supported": ["plain"]],
                       ["token_endpoint": "http://login.example.org/token"],
                       ["token_endpoint": "https://192.168.1.1/token"]] as [[String: Any]] {
            let service = service(change)
            await refuses(.unavailable, { try await LoginService.find(for: send, identity: identity(), using: service.connection) }, "\(change)")
        }
        let service = service()
        // Someone else's resource must not get a token for this address, or the other way around.
        await service.change(resourcePage, 200, #"{"resource": "https://other.example/", "authorization_servers": ["https://login.example.org"]}"#)
        await refuses(.unavailable) { try await LoginService.find(for: send, identity: identity(), using: service.connection) }
        await refuses(.unavailable) { try await LoginService.find(for: send, using: service.connection) }
        await service.change(resourcePage, 302, "")
        await refuses(.unavailable) { try await LoginService.find(for: send, identity: identity(), using: service.connection) }
    }

    func testRegistersWhenItsAddressIsNotRead() async throws {
        let service = service(["client_id_metadata_document_supported": false,
                               "registration_endpoint": "https://login.example.org/register"])
        let login = try await LoginService.find(for: send, identity: identity(), using: service.connection)
        let request = try await login.start(as: app, using: service.connection)
        XCTAssertTrue(request.page.absoluteString.contains("client_id=registered&"))
        await service.change("https://login.example.org/register", 201,
                             #"{"client_id": "x", "client_secret": "y", "token_endpoint_auth_method": "client_secret_basic"}"#)
        await refuses(.unavailable) { try await login.start(as: app, using: service.connection) }
        let known = ClientApp(name: "Sample", address: nil, redirect: app.redirect, ids: ["https://login.example.org": "known"])
        let prepared = try await login.start(as: known, using: service.connection)
        XCTAssertTrue(prepared.page.absoluteString.contains("client_id=known&"))
        let closed = self
        await closed.refuses(.unavailable) {
            let service = UFBTests.service(["client_id_metadata_document_supported": false])
            return try await LoginService.find(for: send, identity: identity(), using: service.connection)
                .start(as: app, using: service.connection)
        }
    }

    func testOpenIDSettingsBelowAPath() async throws {
        let service = service()
        let issuer = "https://login.example.org/team"
        await service.change(resourcePage + "/alice/", 200,
                             #"{"resource": "https://feedback.example.net/alice/", "authorization_servers": ["\#(issuer)"]}"#)
        await service.change(issuer + "/.well-known/openid-configuration", 200, settings(["issuer": issuer]))
        let address = url("https://feedback.example.net/alice/feedback")
        var alice = identity()
        alice.resource = url("https://feedback.example.net/alice/")
        _ = try await LoginService.find(for: address, identity: alice, using: service.connection)
        await refuses(.unavailable) { try await LoginService.find(for: send, identity: alice, using: service.connection) }
        let asked = await service.requests.prefix(4).map(\.url?.path)
        XCTAssertEqual(asked, ["/.well-known/oauth-protected-resource/alice", "/.well-known/oauth-authorization-server/team",
                               "/.well-known/openid-configuration/team", "/team/.well-known/openid-configuration"])
    }

    func testTokenStaysWithItsReceiver() async throws {
        let service = service()
        let signIn = try await signIn(service)
        let connection = service.connection.signedIn(signIn)
        for (address, expected) in [("https://feedback.example.net/x", "Bearer one"), ("https://files.example.net/x", nil)] {
            _ = try await connection.perform(URLRequest(url: url(address)))
            let sent = await service.requests.last?.value(forHTTPHeaderField: "Authorization")
            XCTAssertEqual(sent, expected)
        }
    }

    func testRenewAndRevoke() async throws {
        let service = service()
        let signIn = try await signIn(service)
        await service.change(tokenPage, 200, #"{"access_token": "two", "token_type": "Bearer"}"#)
        let renewed = try await signIn.renewed(using: service.connection)
        XCTAssertEqual(renewed.id, signIn.id)
        XCTAssertEqual(renewed.token, Token(access: "two", refresh: "again", expires: nil))
        let form = await service.form
        XCTAssertEqual(form["resource"], "https://feedback.example.net/")
        await service.change(tokenPage, 400, #"{"error": "invalid_grant"}"#)
        await refuses(.ended) { try await renewed.renewed(using: service.connection) }
        await service.change(tokenPage, 503, "")
        do {
            _ = try await renewed.renewed(using: service.connection)
            XCTFail("Renewed")
        } catch let refusal as RefusedReport { XCTAssertEqual(refusal.status, 503) }
        await service.change(tokenPage, 200, "{\"access_token\": \"a\\r\\nX: y\", \"token_type\": \"Bearer\"}")
        await refuses(.refused) { try await renewed.renewed(using: service.connection) }
        await renewed.revoke(using: service.connection)
        let ended = await service.form
        XCTAssertEqual(ended["token"], "again")
    }

    func testPersonalDescriptionCannotMoveTheReport() async throws {
        let service = service()
        let signIn = try await signIn(service)
        var site = try Site(description: Data("""
            {"name": "Lab", "visibility": "private", "send": {"url": "https://feedback.example.net/feedback"},
             "identity": {"resource": "https://feedback.example.net/", "site": "https://feedback.example.net/me"}}
            """.utf8), from: url("https://example.net"))
        await service.change("https://feedback.example.net/me", 200, """
            {"name": "Other", "visibility": "public", "person": "sam@example.org", "tracker": {"page": "/mine"},
             "send": {"url": "https://feedback.example.net/elsewhere", "maxBytes": 9}}
            """)
        let own = try await site.personal(for: signIn, using: service.connection)
        XCTAssertEqual([own.name, own.person, own.send?.url.path, own.trackerPage?.path], ["Lab", "sam@example.org", "/feedback", "/mine"])
        XCTAssertEqual(own.visibility, .private)
        XCTAssertEqual(own.send?.maxBytes, 9)
        site.identity = nil
        let same = try await site.personal(for: signIn, using: service.connection)
        XCTAssertEqual(same, site)
    }

    func testRefusalSaysWhereToSignIn() async throws {
        func refusal(_ challenge: String, status: Int = 401) async throws -> RefusedReport {
            let connection = Connection { request in
                (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                         headerFields: ["WWW-Authenticate": challenge])!)
            }
            do { _ = try await connection.send(Report(message: "Hi"), to: .init(url: send)) }
            catch let refusal as RefusedReport { return refusal }
            throw URLError(.unknown)
        }
        let good = try await refusal("Bearer resource_metadata=\"\(resourcePage)\", scope=\"a b\"")
        XCTAssertEqual(good.resourceMetadata?.absoluteString, resourcePage)
        XCTAssertEqual(good.scope, "a b")
        let login = try await LoginService.find(for: send, refusal: good, using: service().connection)
        XCTAssertEqual(login.scope, "a b")
        for (challenge, status) in [("Bearer", 401), ("Bearer resource_metadata=\"\(resourcePage)\"", 403),
                                    ("Other resource_metadata=\"\(resourcePage)\"", 401),
                                    ("Bearer resource_metadata=\"https://10.0.0.1/\"", 401)] {
            let refusal = try await refusal(challenge, status: status)
            XCTAssertNil(refusal.resourceMetadata, challenge)
        }
    }
}
