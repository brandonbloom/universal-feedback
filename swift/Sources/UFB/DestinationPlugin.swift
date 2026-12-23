import Foundation

/// A possible recipient. Matching an address does not verify availability or authorize delivery.
public struct DestinationMatch: Equatable, Sendable {
    public let pluginID: String
    public let name: String
    /// A stable identifier for this destination. It need not be a web page or a POST endpoint.
    public let url: URL
}

/// An address recognizer. Hosts choose which plugins to register and which delivery methods to offer.
public struct DestinationPlugin: Identifiable, Sendable {
    public let id: String
    public let name: String
    /// The scheme used for this plugin’s canonical addresses.
    public let scheme: String
    /// Human-readable address patterns for the host’s settings.
    public let patterns: [String]
    /// A broad matcher such as website discovery applies only if no specific destination matches.
    public let fallback: Bool
    private let resolve: @Sendable (String) -> [(name: String, url: URL)]

    /// Match locally, without contacting a service. Return one canonical URL per possible recipient.
    public init(id: String, name: String, scheme: String, patterns: [String], fallback: Bool = false,
                resolve: @escaping @Sendable (String) -> [(name: String, url: URL)]) {
        self.id = id
        self.name = name
        self.scheme = scheme.lowercased()
        self.patterns = patterns
        self.resolve = resolve
        self.fallback = fallback
    }

    /// Look up one plugin’s candidates.
    public func matches(_ text: String) -> [DestinationMatch] {
        Self.matches(text, in: [self])
    }

    /// Find possible recipients without making a network request. If several match, ask the
    /// person to choose. The order is for display only.
    public static func matches(_ text: String, in plugins: [Self] = builtIns) -> [DestinationMatch] {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return [] }
        let scheme = address.prefix { $0 != ":" }.lowercased()
        let explicit = address.contains(":") && (scheme.hasPrefix("ufb+") || scheme == "mailto")
        typealias Candidate = (plugin: String, match: DestinationMatch)
        var specific: [Candidate] = []
        var fallback: [Candidate] = []
        for plugin in plugins where !explicit || scheme == plugin.scheme {
            for (name, url) in plugin.resolve(address) where url.scheme?.lowercased() == plugin.scheme {
                let match = DestinationMatch(pluginID: plugin.id, name: name, url: url)
                if plugin.fallback { fallback.append((plugin.name, match)) }
                else { specific.append((plugin.name, match)) }
            }
        }
        func key(_ item: Candidate) -> (String, String, String, String) {
            (item.plugin, item.match.name, item.match.url.absoluteString, item.match.pluginID)
        }
        let found = specific.isEmpty ? fallback : specific
        var seen = Set<String>()
        return found.sorted { key($0) < key($1) }.compactMap {
            seen.insert($0.match.url.absoluteString).inserted ? $0.match : nil
        }
    }

    public static let builtIns: [Self] = [.email, .github, .website]

    public static let email = Self(id: "email", name: "Email", scheme: "mailto",
                                   patterns: ["name@example.org", "mailto:name@example.org"]) { address in
        let text = address.lowercased().hasPrefix("mailto:") ? String(address.dropFirst(7)) : address
        let pattern = #"\A(?=.{1,64}@)[A-Za-z0-9_+-]+(\.[A-Za-z0-9_+-]+)*@([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\z"#
        guard text.utf8.count <= 254, text.range(of: pattern, options: .regularExpression) != nil,
              let url = URL(string: "mailto:" + text) else { return [] }
        return [(text, url)]
    }

    public static let website = Self(id: "website", name: "Website", scheme: "https",
                                     patterns: ["example.org", "https://example.org/page"], fallback: true) { address in
        guard let page = try? pageAddress(address), page.scheme?.lowercased() == "https",
              let host = page.host?.lowercased(), host.contains(".") || address.contains("://"),
              !address.hasPrefix("127.0.0.1:") else { return [] }
        var origin = URLComponents()
        origin.scheme = "https"
        origin.host = host
        origin.port = page.port == 443 ? nil : page.port
        guard let url = origin.url else { return [] }
        return [(url.absoluteString, url)]
    }
}
