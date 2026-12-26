import Foundation

/// Whether a site would like to know who is writing, as
/// [the identity spec](https://ufb.brandonbloom.name/identity.html) describes.
public struct Identity: Sendable, Equatable {
    /// The site refuses a report without identity. Say so before the person writes one.
    public var required = false
    /// What the person gets out of it, in the site's own words. Show it as plain text.
    public var why: String?
    /// Every address that a sign-in here covers. Nil if the site has no sign-in to offer.
    public var resource: URL?
    /// Where a signed-in person gets a description made for them.
    public var site: URL?
    /// Where Apple's App Attest can stand in for a sign-in.
    public var appAttest: URL?

    /// Describe a receiver yourself, such as one built into your app.
    public init(required: Bool = false, why: String? = nil, resource: URL? = nil) {
        self.required = required
        self.why = why
        self.resource = resource
    }

    init(_ value: [String: Any], send: URL?, from base: URL) {
        func link(_ value: Any?) -> URL? { (value as? String).flatMap { try? resolve($0, from: base) } }
        required = value["required"] as? Bool ?? false
        why = (value["why"] as? String).flatMap(plainText)
        // A sign-in that doesn't cover the address for reports would be no use there.
        if let address = value["resource"] as? String, URL(string: address)?.host != nil,
           let resource = link(address), resource.query == nil, resource.fragment == nil,
           send.map({ covers(resource, $0) }) ?? true { self.resource = resource }
        site = link(value["site"]).flatMap { page in resource.flatMap { covers($0, page) ? page : nil } }
        let proof = (value["device"] as? [String: Any])?["apple-app-attest"] as? [String: Any]
        appAttest = link(proof?["url"])
    }
}

/// Why a person can't sign in.
public enum SignInError: LocalizedError, Equatable {
    /// The site offers no sign-in that this app can use.
    case unavailable
    /// The login service refused, or answered in a way that can't be trusted.
    case refused
    /// The sign-in is over. Offer to sign in again.
    case ended

    public var errorDescription: String? {
        switch self {
        case .unavailable: "This app can’t sign in there."
        case .refused: "The sign-in wasn’t completed."
        case .ended: "Your sign-in has ended."
        }
    }
}

/// How your app introduces itself to login services that have never heard of it.
public struct ClientApp: Sendable {
    let name: String
    let address: URL?
    let redirect: URL
    let ids: [String: String]

    /// - Parameters:
    ///   - address: A web address with the app's client ID metadata document.
    ///   - redirect: Where the login service returns to, such as `org.example.app:/signed-in`.
    ///   - ids: Client IDs that you registered, by the login service's issuer.
    public init(name: String, address: URL?, redirect: URL, ids: [String: String] = [:]) {
        self.name = name
        self.address = address
        self.redirect = redirect
        self.ids = ids
    }
}

/// Where people sign in for a site. Show ``host`` before opening it.
public struct LoginService: Sendable {
    /// The domain of the page that asks for the login.
    public var host: String { authorization.host ?? "" }
    let issuer: String
    let resource: URL
    let scope: String?
    let authorization, token: URL
    let registration, revocation: URL?
    let readsAppAddress, namesIssuer: Bool

    /// Find the login service for an address. This contacts the site and the service, and says nothing about the report.
    ///
    /// - Parameters:
    ///   - address: Where the sign-in will be used, such as ``Site/Destination/url``.
    ///   - identity: From the site's description.
    ///   - refusal: The site's 401, if it gave one.
    public static func find(for address: URL, identity: Identity? = nil, refusal: RefusedReport? = nil,
                            using connection: Connection = .direct) async throws -> LoginService {
        guard let page = refusal?.resourceMetadata ?? identity?.resource.flatMap({ wellKnown("oauth-protected-resource", $0) })
        else { throw SignInError.unavailable }
        let site = try await read(page, using: connection)
        guard let name = site["resource"] as? String, let resource = try? checkAddress(URL(string: name)),
              covers(resource, address), let issuer = (site["authorization_servers"] as? [String])?.first,
              let start = try? resolve(issuer, from: page) else { throw SignInError.unavailable }
        let scope = refusal?.scope ?? (site["scopes_supported"] as? [String])?.joined(separator: " ")
        for page in settings(of: start) {
            let service: [String: Any]
            do { service = try await read(page, using: connection) } catch SignInError.unavailable { continue }
            return try LoginService(service, issuer: issuer, start: start, resource: resource, scope: scope)
        }
        throw SignInError.unavailable
    }

    private init(_ service: [String: Any], issuer: String, start: URL, resource: URL, scope: String?) throws {
        func link(_ name: String) -> URL? { (service[name] as? String).flatMap { try? resolve($0, from: start) } }
        // Without S256, someone who catches the answer could use it.
        guard service["issuer"] as? String == issuer, let authorization = link("authorization_endpoint"),
              let token = link("token_endpoint"),
              (service["code_challenge_methods_supported"] as? [String])?.contains("S256") == true
        else { throw SignInError.unavailable }
        self.issuer = issuer
        self.resource = resource
        self.scope = scope
        self.authorization = authorization
        self.token = token
        registration = link("registration_endpoint")
        revocation = link("revocation_endpoint")
        readsAppAddress = service["client_id_metadata_document_supported"] as? Bool ?? false
        namesIssuer = service["authorization_response_iss_parameter_supported"] as? Bool ?? false
    }

    private static func read(_ page: URL, using connection: Connection) async throws -> [String: Any] {
        do {
            let data = try await connection.request("GET", page, timeout: 15)
            guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw SignInError.unavailable }
            return answer
        } catch is RefusedReport { throw SignInError.unavailable }
    }

    /// Where a service may keep its settings: RFC 8414, then OpenID Connect.
    private static func settings(of issuer: URL) -> [URL] {
        var pages = [wellKnown("oauth-authorization-server", issuer), wellKnown("openid-configuration", issuer)]
        if !["", "/"].contains(issuer.path) {
            pages.append(issuer.appendingPathComponent(".well-known/openid-configuration"))
        }
        return pages.compactMap { $0 }
    }

    private static func wellKnown(_ name: String, _ address: URL) -> URL? {
        guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: true) else { return nil }
        let path = parts.percentEncodedPath
        parts.percentEncodedPath = "/.well-known/" + name + (path == "/" ? "" : path)
        return parts.url
    }

    /// Prepare a sign-in. Open its ``SignInRequest/page`` in the system browser or sign-in sheet, never in your own web view.
    public func start(as app: ClientApp, using connection: Connection = .direct) async throws -> SignInRequest {
        try await SignInRequest(service: self, app: app, clientID: clientID(for: app, using: connection))
    }

    private func clientID(for app: ClientApp, using connection: Connection) async throws -> String {
        if let id = app.ids[issuer] { return id }
        if readsAppAddress, let address = app.address { return address.absoluteString }
        guard let registration else { throw SignInError.unavailable }
        var about: [String: Any] = [
            "client_name": app.name, "redirect_uris": [app.redirect.absoluteString], "application_type": "native",
            "token_endpoint_auth_method": "none", "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
        ]
        if let scope { about["scope"] = scope }
        do {
            let data = try await connection.request("POST", registration, type: "application/json",
                                                    body: JSONSerialization.data(withJSONObject: about))
            let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            // A copy of an app can't keep a secret, so there is no use for one.
            guard let id = answer?["client_id"] as? String, !id.isEmpty,
                  answer?["token_endpoint_auth_method"] as? String ?? "none" == "none"
            else { throw SignInError.unavailable }
            return id
        } catch is RefusedReport { throw SignInError.unavailable }
    }
}

/// A sign-in that has started. Keep it only until the browser returns.
public struct SignInRequest: Sendable {
    /// The page to open.
    public let page: URL
    /// The scheme of the address that the browser returns to.
    public var returnScheme: String { redirect.scheme ?? "" }
    private let service: LoginService
    private let redirect: URL
    private let clientID, state, verifier: String

    init(service: LoginService, app: ClientApp, clientID: String) throws {
        self.service = service
        self.clientID = clientID
        redirect = app.redirect
        state = randomText()
        verifier = randomText()
        var query = [
            ("response_type", "code"), ("client_id", clientID), ("redirect_uri", redirect.absoluteString),
            ("state", state), ("code_challenge", base64URL(sha256(Data(verifier.utf8)))),
            ("code_challenge_method", "S256"), ("resource", service.resource.absoluteString),
        ]
        if let scope = service.scope, !scope.isEmpty { query.append(("scope", scope)) }
        guard var parts = URLComponents(url: service.authorization, resolvingAgainstBaseURL: true)
        else { throw SignInError.unavailable }
        parts.percentEncodedQuery = [parts.percentEncodedQuery, form(query)].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: "&")
        guard let page = parts.url else { throw SignInError.unavailable }
        self.page = page
    }

    /// Finish with the address that the browser returned to.
    public func finish(_ returned: URL, using connection: Connection = .direct) async throws -> SignIn {
        guard let parts = URLComponents(url: returned, resolvingAgainstBaseURL: true),
              returned.scheme?.lowercased() == redirect.scheme?.lowercased(),
              returned.host ?? "" == redirect.host ?? "", returned.path == redirect.path else { throw SignInError.refused }
        let items = parts.queryItems ?? []
        // A repeated value could mean one thing here and another at the service.
        guard Set(items.map(\.name)).count == items.count else { throw SignInError.refused }
        let answer = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        guard answer["state"] == state, answer["iss"].map({ $0 == service.issuer }) ?? !service.namesIssuer,
              answer["error"] == nil, let code = answer["code"], !code.isEmpty else { throw SignInError.refused }
        let fields = [
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirect.absoluteString),
            ("client_id", clientID), ("code_verifier", verifier), ("resource", service.resource.absoluteString),
        ]
        do {
            let token = try await Token.request(fields, from: service.token, using: connection)
            return SignIn(resource: service.resource, clientID: clientID, tokenAddress: service.token,
                          revocation: service.revocation, token: token)
        } catch is RefusedReport { throw SignInError.refused }
    }
}

/// Access to one site as one person. Keep it in the system's protected storage, and never in a report, a draft or a log.
public struct SignIn: Codable, Sendable, Equatable, Identifiable, CustomStringConvertible, CustomDebugStringConvertible {
    /// Made up on this device. It stays the same when the sign-in is renewed.
    public let id: UUID
    /// Every address that this covers.
    public let resource: URL
    /// Who is signed in, for display, from ``Site/person``.
    public var person: String?
    let clientID: String
    let tokenAddress: URL
    let revocation: URL?
    var token: Token

    init(resource: URL, clientID: String, tokenAddress: URL, revocation: URL?, token: Token) {
        id = UUID()
        self.resource = resource
        self.clientID = clientID
        self.tokenAddress = tokenAddress
        self.revocation = revocation
        self.token = token
    }

    /// Use a token that another program on this device keeps, such as a command-line tool.
    /// Only that program can renew it or end it, so ask it again each time instead of saving this.
    @_spi(Apps) public init(resource: URL, person: String?, borrowing token: String) throws {
        guard Token.isSafe(token) else { throw SignInError.unavailable }
        self.init(resource: resource, clientID: "", tokenAddress: resource, revocation: nil,
                  token: Token(access: token, refresh: nil, expires: nil))
        self.person = person
    }

    public var description: String { "SignIn(\(resource.host ?? ""))" }
    public var debugDescription: String { description }

    /// Whether it may be used for an address.
    public func covers(_ address: URL) -> Bool { UFB.covers(resource, address) }

    /// Whether it ends that soon. The site can still end it earlier.
    public func expires(within seconds: TimeInterval) -> Bool {
        token.expires.map { $0 <= Date().addingTimeInterval(seconds) } ?? false
    }

    /// Continue without asking the person. Throws ``SignInError/ended`` if that isn't possible.
    /// Save the result, because the old one may stop working.
    public func renewed(using connection: Connection = .direct) async throws -> SignIn {
        guard let refresh = token.refresh else { throw SignInError.ended }
        let fields = [("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", clientID),
                      ("resource", resource.absoluteString)]
        do {
            var result = self
            result.token = try await Token.request(fields, from: tokenAddress, using: connection)
            if result.token.refresh == nil { result.token.refresh = refresh }
            return result
        } catch let refusal as RefusedReport {
            guard [400, 401].contains(refusal.status) else { throw refusal }
            throw SignInError.ended
        }
    }

    /// Tell the login service that this is over. Delete your copy first, because the service may not answer.
    public func revoke(using connection: Connection = .direct) async {
        guard let revocation else { return }
        // Ending the longer one ends both at most services.
        let fields = [("token", token.refresh ?? token.access), ("client_id", clientID)]
        _ = try? await connection.request("POST", revocation, type: formType, body: Data(form(fields).utf8), timeout: 15)
    }
}

struct Token: Codable, Sendable, Equatable {
    let access: String
    var refresh: String?
    let expires: Date?

    /// Nothing here may add to the header.
    static func isSafe(_ token: String) -> Bool { !token.isEmpty && token.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7f } }

    static func request(_ fields: [(String, String)], from address: URL, using connection: Connection) async throws -> Token {
        let data = try await connection.request("POST", address, type: formType, body: Data(form(fields).utf8))
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (answer["token_type"] as? String)?.lowercased() == "bearer",
              let access = answer["access_token"] as? String, isSafe(access) else { throw SignInError.refused }
        let seconds = (answer["expires_in"] as? NSNumber)?.doubleValue ?? (answer["expires_in"] as? String).flatMap(Double.init)
        return Token(access: access, refresh: answer["refresh_token"] as? String,
                     expires: seconds.map { Date().addingTimeInterval($0) })
    }
}

extension Connection {
    /// Send a sign-in along, but only to addresses that it covers.
    public func signedIn(_ signIn: SignIn) -> Connection {
        Connection { request in
            var request = request
            if let url = request.url, signIn.covers(url) {
                request.setValue("Bearer " + signIn.token.access, forHTTPHeaderField: "Authorization")
            }
            return try await perform(request)
        }
    }
}

extension Site {
    /// Read what the site has for this person. It can change the limits and the tracker, and says who they are.
    /// It never changes where a report goes or who can read it.
    public func personal(for signIn: SignIn, using connection: Connection = .direct) async throws -> Site {
        guard let page = identity?.site, signIn.covers(page) else { return self }
        let own = try Site(description: await connection.signedIn(signIn).request("GET", page, timeout: 15), from: page)
        var result = self
        result.person = own.person
        result.trackerPage = own.trackerPage ?? trackerPage
        result.reports = own.reports ?? reports
        if let send = own.send {
            result.send?.accepts = send.accepts
            result.send?.maxBytes = send.maxBytes
            result.send?.later = send.later
        }
        return result
    }
}

/// Whether an address is at a resource or below it, by whole path segments.
func covers(_ resource: URL, _ address: URL) -> Bool {
    func place(_ url: URL) -> (origin: String, path: [String])? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), parts.user == nil, parts.password == nil else { return nil }
        var path = parts.percentEncodedPath.components(separatedBy: "/").dropFirst()
        // A site could take these for another folder.
        guard !path.contains(where: { [".", ".."].contains($0.removingPercentEncoding ?? "..") }) else { return nil }
        if path.last == "" { path.removeLast() }
        return ("\(scheme)://\(host):\(parts.port ?? (scheme == "https" ? 443 : 80))", Array(path))
    }
    guard let resource = place(resource), let address = place(address) else { return false }
    return resource.origin == address.origin && address.path.starts(with: resource.path)
}

private let formType = "application/x-www-form-urlencoded"

func form(_ fields: [(String, String)]) -> String {
    let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return fields.map { name, value in
        name + "=" + (value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")
    }.joined(separator: "&")
}

private func base64URL(_ bytes: [UInt8]) -> String {
    Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

// Swift's own generator is suitable for secrets on every system it runs on.
private func randomText() -> String { base64URL((0..<32).map { _ in UInt8.random(in: .min ... .max) }) }
