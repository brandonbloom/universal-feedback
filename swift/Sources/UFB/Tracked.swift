import Foundation

/// A sent report, as its tracker describes it. Lists leave out the messages.
public struct TrackedReport: Decodable, Sendable, Equatable {
    public struct Message: Decodable, Sendable, Equatable {
        public let id, time, from, text: String?
        /// Who wrote it, if the tracker names people.
        @_spi(Apps) public var author: String?
        public var isFromTeam: Bool { from == "team" }

        private enum CodingKeys: String, CodingKey { case id, time, from, text }

        init(id: String?, time: String?, from: String?, text: String?, author: String?) {
            self.id = id
            self.time = time
            self.from = from
            self.text = text
            self.author = author
        }
    }

    /// The report's address.
    public let report: String
    /// When it arrived, in RFC 3339 form.
    public let received: String
    public let id, ref, page, subject: String?
    /// A few words from the team, such as Fixed in 2.5.
    public let status: String?
    /// Whether the team is waiting for an answer.
    public let needsReply: Bool?
    /// Paths of files that haven't arrived.
    public let missing: [String]?
    /// The conversation, oldest first.
    public let messages: [Message]?
    /// Who can read this report and its replies, if that differs from ``Site/visibility``.
    public var visibility: Site.Visibility? { ownVisibility.flatMap(Site.Visibility.init) }
    private let ownVisibility: String?

    private enum CodingKeys: String, CodingKey {
        case report, received, id, ref, page, subject, status, needsReply, missing, messages
        case ownVisibility = "visibility"
    }

    /// Describe a report from a tracker that has a form of its own.
    init(report: String, received: String, ref: String?, page: String?, subject: String?, status: String?, messages: [Message]) {
        self.report = report
        self.received = received
        self.ref = ref
        self.page = page
        self.subject = subject
        self.status = status
        self.messages = messages
        id = nil
        needsReply = nil
        missing = nil
        ownVisibility = nil
    }
}

extension Connection {
    /// Read one report from the address in ``Delivery/report``.
    public func report(_ address: URL) async throws -> TrackedReport {
        try JSONDecoder().decode(TrackedReport.self, from: await request("GET", checkAddress(address)))
    }

    /// List the person's own reports, newest first, from ``Site/reports``.
    ///
    /// - Returns: One page of reports, and the address of the next page if there is one.
    public func reports(_ address: URL) async throws -> (reports: [TrackedReport], next: URL?) {
        struct Page: Decodable {
            let reports: [TrackedReport]
            let next: String?
        }
        let page = try JSONDecoder().decode(Page.self, from: await request("GET", checkAddress(address)))
        return (page.reports, try page.next.map { try resolve($0, from: address) })
    }

    /// Answer the team. The answer is a report too.
    public func reply(_ answer: Report, to address: URL) async throws -> Delivery {
        try await send(answer, to: Site.Destination(url: address, later: true))
    }

    /// Remove a report from its tracker after the person confirms.
    public func remove(_ address: URL) async throws {
        _ = try await request("DELETE", checkAddress(address))
    }
}
