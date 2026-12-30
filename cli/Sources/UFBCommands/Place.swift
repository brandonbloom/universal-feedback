import Foundation
@_spi(Apps) import UFB

/// Where a command goes, and how it gets there.
enum Place {
    /// `owner/repo` on GitHub.
    case repository(String)
    /// The part of a tracker for devices. The program proves itself there.
    case tracker(URL, Connection)
    /// A page of a site, or a receiver on this computer.
    case site(String, Connection)

    init(_ text: String) throws {
        let host = CommandHost.current
        if let port = UInt16(text), port > 0 {
            self = .site("http://127.0.0.1:\(port)", host.connection)
        } else if let match = DestinationPlugin.github.matches(text).first {
            self = .repository(match.name)
        } else if let resource = Self.resource(text), resource.path.count > 1 || text == host.preset {
            guard let connection = host.proves(text) else { throw NeedsApp() }
            self = .tracker(resource, connection)
        } else {
            self = .site(text, host.connection)
        }
    }

    /// The place that `--to` names, or the one that needs no naming.
    static func chosen(_ text: String?) throws -> Place {
        guard let text = text ?? CommandHost.current.preset else { throw Problem("Say where feedback goes with --to or UFB_URL.") }
        return try Place(text)
    }

    /// The place that has a report. One that belongs to nobody known here is read as nobody.
    static func holding(_ report: String, to text: String? = nil) throws -> (place: Place, address: URL) {
        guard let address = URL(string: report), address.scheme != nil else {
            throw Problem("Use the report address that send printed.")
        }
        if let repository = GitHubIssues.repository(of: address) { return (.repository(repository), address) }
        for place in [text, CommandHost.current.preset].compactMap({ $0 }) {
            if let resource = resource(place), Site.covers(resource, address) { return (try Place(place), address) }
        }
        return (.site(report, CommandHost.current.connection), address)
    }

    /// An HTTPS address with a path that ends in a slash.
    private static func resource(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, text.hasSuffix("/") else { return nil }
        return url
    }

    /// Reaches a report here.
    var connection: Connection {
        switch self {
        case .repository: CommandHost.current.connection
        case .tracker(_, let connection), .site(_, let connection): connection
        }
    }

    /// What the place says about itself, or nil on GitHub.
    func site() async throws -> Site? {
        switch self {
        case .repository: nil
        case .tracker(let resource, let connection): try await Site.find(in: resource, using: connection)
        case .site(let page, let connection): try await Site.find(page, using: connection)
        }
    }
}
