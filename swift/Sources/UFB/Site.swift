import Foundation

/// Where a site takes feedback, in its own words. Show the name, address and visibility
/// to the person before sending.
public struct Site: Sendable, Equatable {
    public enum Visibility: String, Sendable { case `public`, `private` }

    /// An address that takes reports, and what it accepts.
    public struct Destination: Sendable, Equatable {
        public let url: URL
        /// Media types.
        public var accepts: [String]
        public var maxBytes: Int?
        /// Whether files may follow a report.
        public var later: Bool

        public init(url: URL, accepts: [String] = ["text/markdown", "application/zip"],
                    maxBytes: Int? = nil, later: Bool = false) {
            self.url = url
            self.accepts = accepts
            self.maxBytes = maxBytes
            self.later = later
        }
    }

    public var name: String?
    /// Nil if the site doesn't say.
    public var visibility: Visibility?
    public var privacy: URL?
    /// Nil if the site takes feedback only by email.
    public var send: Destination?
    /// Where to email feedback. Nil if the site has an address for reports.
    public var email: String?
    /// Where to report a security problem privately. ``SecurityContact/find(_:site:using:)``
    /// also looks for a `security.txt` file.
    public var security: SecurityContact?
    /// The reporter's own reports as a web page, and for ``Connection/reports(_:)``.
    public var trackerPage, reports: URL?
    /// Nil if the site doesn't ask who is writing.
    public var identity: Identity?
    /// Who is signed in, for display. Only ``personal(for:using:)`` gives it.
    public internal(set) var person: String?

    /// Find out where a site takes feedback. Only the site's origin is contacted.
    /// Call this when the person opens feedback.
    ///
    /// - Parameter page: A domain, or the address of a page on the site.
    public static func find(_ page: String, using connection: Connection = .direct) async throws -> Site {
        let address = try pageAddress(page)
        guard let base = URL(string: "/.well-known/ufb.json", relativeTo: address)?.absoluteURL else {
            throw InvalidReport("Use an HTTPS address.")
        }
        return try Site(description: await connection.request("GET", base), from: base)
    }

    /// Read what a part of a site says about itself, such as the part for devices. It has to take reports itself.
    @_spi(Apps) public static func find(in resource: URL, using connection: Connection = .direct) async throws -> Site {
        let page = resource.appendingPathComponent(".well-known/ufb.json")
        let site = try Site(description: await connection.request("GET", checkAddress(page)), from: page)
        guard let send = site.send, covers(resource, send.url) else {
            throw InvalidReport("This site sends feedback somewhere else.")
        }
        return site
    }

    /// Whether an address is at a resource or below it.
    @_spi(Apps) public static func covers(_ resource: URL, _ address: URL) -> Bool { UFB.covers(resource, address) }

    /// Describe a site yourself, such as one built into your app.
    public init(send: Destination? = nil) { self.send = send }

    init(description: Data, from base: URL) throws {
        guard description.count <= 32 << 10,
              let site = try? JSONSerialization.jsonObject(with: description) as? [String: Any] else {
            throw InvalidReport("This site’s feedback description can’t be read.")
        }
        func text(_ value: Any?) -> String? {
            let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return text == "" ? nil : text
        }
        func link(_ value: Any?) -> URL? { text(value).flatMap { try? resolve($0, from: base) } }

        name = (site["name"] as? String).flatMap(plainText)
        person = (site["person"] as? String).flatMap(plainText)
        visibility = text(site["visibility"]).flatMap(Visibility.init)
        privacy = link(site["privacy"])
        security = text(site["security"]).flatMap { SecurityContact($0) }
        let tracker = site["tracker"] as? [String: Any]
        trackerPage = link(tracker?["page"])
        reports = link(tracker?["reports"])
        if let options = site["send"] as? [String: Any], let address = text(options["url"]) {
            var send = Destination(url: try resolve(address, from: base))
            if let accepts = options["accepts"] as? [String] { send.accepts = accepts }
            if let limit = options["maxBytes"] as? Int, limit > 0 { send.maxBytes = limit }
            send.later = options["later"] as? Bool ?? false
            self.send = send
        } else if let email = text(site["email"]) {
            self.email = email
        } else {
            throw InvalidReport("This site doesn’t say where to send feedback.")
        }
        identity = (site["identity"] as? [String: Any]).map { Identity($0, send: send?.url, from: base) }
    }
}

/// One line to show. Hidden characters could make it read as something else.
func plainText(_ value: String) -> String? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: " "
        default: scalar
        }
    }))
}

/// What a receiver said after storing a report.
public struct Delivery: Sendable, Equatable {
    /// A short name for the report, such as Corkboard #45.
    public let ref: String?
    /// A web page to follow the report. Keep it private, because it may work for anyone.
    public let page: URL?
    /// The report's address for ``Connection/report(_:)`` and ``Connection/reply(_:to:)``.
    public let report: URL?
    /// Paths of files that still have to arrive.
    public internal(set) var missing: [String]

    public init(ref: String? = nil, page: URL? = nil, report: URL? = nil, missing: [String] = []) {
        self.ref = ref
        self.page = page
        self.report = report
        self.missing = missing
    }
}

extension Connection {
    /// Send a report that the person approved. Sending the same one again is safe.
    ///
    /// If the report is larger than the site accepts and the site allows it, the files
    /// follow the message.
    ///
    /// - Parameter stored: Called once the message itself is safe.
    public func send(_ report: Report, to destination: Site.Destination,
                     stored: @Sendable (Delivery) async -> Void = { _ in }) async throws -> Delivery {
        let url = try checkAddress(destination.url)
        let limit = destination.maxBytes ?? .max
        var sending = report
        var (type, body) = try encode(sending, accepts: destination.accepts)
        if body.count > limit, !report.files.isEmpty, destination.later {
            sending = try report.withoutFiles()
            (type, body) = try encode(sending, accepts: destination.accepts)
        }
        guard body.count <= limit else { throw InvalidReport("This report is larger than the site accepts.") }

        var (delivery, uploads) = delivery(try await request("POST", url, type: type, body: body), from: url)
        await stored(delivery)
        for path in delivery.missing {
            guard sending.later.contains(path), let file = report.files[path], let address = uploads[path]
            else { continue }
            _ = try await request("PUT", resolve(address, from: url), type: "application/octet-stream", body: file)
            delivery.missing.removeAll { $0 == path }
        }
        return delivery
    }

    /// Send a finished report as it is. The receiver checks it.
    @_spi(Apps) public func send(_ finished: Data, type: String, to destination: Site.Destination) async throws -> Delivery {
        let url = try checkAddress(destination.url)
        guard destination.accepts.contains(type) else { throw InvalidReport("This site doesn’t accept this kind of report.") }
        guard finished.count <= destination.maxBytes ?? .max else { throw InvalidReport("This report is larger than the site accepts.") }
        return delivery(try await request("POST", url, type: type, body: finished), from: url).delivery
    }

    private func delivery(_ data: Data, from url: URL) -> (delivery: Delivery, uploads: [String: String]) {
        // The report is stored, whatever the answer says.
        let answer = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let uploads = answer["uploads"] as? [String: String] ?? [:]
        func link(_ name: String) -> URL? { (answer[name] as? String).flatMap { try? resolve($0, from: url) } }
        return (Delivery(ref: answer["ref"] as? String, page: link("page"), report: link("report"), missing: uploads.keys.sorted()), uploads)
    }

    private func encode(_ report: Report, accepts: [String]) throws -> (String, Data) {
        if report.files.isEmpty, accepts.contains("text/markdown") {
            return ("text/markdown", Data(report.markdown.utf8))
        }
        guard accepts.contains("application/zip") else {
            throw InvalidReport("This site doesn’t accept this kind of report.")
        }
        return ("application/zip", try report.archive())
    }
}
