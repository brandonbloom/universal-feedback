import Foundation

/// Where to report a security problem privately. It is a claim by the site,
/// so show it to the person before sending anything.
public struct SecurityContact: Sendable, Equatable {
    public enum Way: Sendable, Equatable {
        case email(String)
        /// Open the page only when the person asks. Never put the report in its address.
        case page(URL)
        /// Show the number. Nothing can be sent to it.
        case phone(String)
    }

    /// Who named this contact.
    public enum Source: String, Sendable {
        case securityText = "security.txt"
        case description = "ufb.json"
        case gitHub = "GitHub"
    }

    public let way: Way
    public internal(set) var source: Source
    public internal(set) var policy, encryption: URL?
    /// The file’s own date has passed, so the contact may be out of date.
    public internal(set) var expired = false

    /// Read an email address or a web page, as `security` in `ufb.json` gives it.
    public init?(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        source = .description
        if let email = Self.mailbox(text) {
            way = .email(email)
        } else if let page = Self.publicPage(text) {
            way = .page(page)
        } else { return nil }
    }

    /// Read a `security.txt` file (RFC 9116). Mistakes elsewhere in the file don’t matter.
    init?(file: String, now: Date = Date()) {
        var contacts = [String]()
        var policy, encryption: URL?
        var expired = false
        for line in file.split(whereSeparator: { ["\n", "\r", "\r\n"].contains($0) }) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch line[..<colon].lowercased() {
            case "contact": contacts.append(value)
            case "policy": policy = policy ?? Self.publicPage(value)
            case "encryption": encryption = encryption ?? Self.publicPage(value)
            case "expires": if let date = Self.date(value), date < now { expired = true }
            default: break
            }
        }
        if let contact = contacts.lazy.compactMap({ SecurityContact($0) }).first {
            self = contact
        } else if let phone = contacts.first(where: { $0.lowercased().hasPrefix("tel:") }) {
            way = .phone(String(phone.dropFirst(4)))
        } else { return nil }
        source = .securityText
        self.policy = policy
        self.encryption = encryption
        self.expired = expired
    }

    /// A public repository’s own page for security reports.
    init?(repository page: URL) {
        let parts = page.path.split(separator: "/").map(String.init)
        guard page.host?.lowercased() == "github.com", parts.count > 1, !Self.notOwners.contains(parts[0]) else { return nil }
        let name = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        guard let url = URL(string: "https://github.com/")?.appendingPathComponent(parts[0])
            .appendingPathComponent(name).appendingPathComponent("security") else { return nil }
        way = .page(url)
        source = .gitHub
    }

    /// Find where a site wants security problems reported. Only the site’s origin is contacted.
    /// Call this only once the person says that the report is about one.
    ///
    /// - Parameters:
    ///   - page: A domain, or the address of a page on the site.
    ///   - site: What ``Site/find(_:using:)`` returned, if the site has a description.
    public static func find(_ page: String, site: Site? = nil,
                            using connection: Connection = .direct) async throws -> SecurityContact? {
        let address = try pageAddress(page)
        if let repository = SecurityContact(repository: address) { return repository }
        guard let url = URL(string: "/.well-known/security.txt", relativeTo: address)?.absoluteURL else { return nil }
        // Most sites have no file.
        let data = try? await connection.request("GET", url, timeout: 8)
        try Task.checkCancellation()
        let listed = data.flatMap { $0.count <= 32 << 10 ? SecurityContact(file: String(decoding: $0, as: UTF8.self)) : nil }
        // A phone number is the last resort.
        if let listed, case .phone = listed.way { return site?.security ?? listed }
        return listed ?? site?.security
    }

    private static let notOwners: Set = [
        "about", "apps", "collections", "enterprise", "explore", "features", "login", "marketplace",
        "notifications", "orgs", "search", "settings", "sponsors", "topics", "users",
    ]

    private static func mailbox(_ text: String) -> String? {
        let bare = text.lowercased().hasPrefix("mailto:") ? String(text.dropFirst(7)) : text
        let email = String(bare.prefix { $0 != "?" })
        return email.range(of: #"\A[^\s@<>,;:/]+@[^\s@<>,;:/]+\z"#, options: .regularExpression) == nil ? nil : email
    }

    // A number for a host is always an address here. Nobody publishes a public one.
    private static func publicPage(_ text: String) -> URL? {
        guard let base = URL(string: "https://example.org"), let named = URL(string: text), named.scheme?.lowercased() == "https",
              let url = try? resolve(text, from: base), let host = url.host, host.contains("."), !host.contains(":"),
              host.range(of: #"\A[0-9.]+\z"#, options: .regularExpression) == nil else { return nil }
        return url
    }

    private static func date(_ text: String) -> Date? {
        let reader = ISO8601DateFormatter()
        if let date = reader.date(from: text) { return date }
        reader.formatOptions.insert(.withFractionalSeconds)
        return reader.date(from: text)
    }
}
