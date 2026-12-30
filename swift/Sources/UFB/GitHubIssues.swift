import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// GitHub Issues as a tracker: open an issue, follow it and answer there, as the person who is signed in.
@_spi(Apps) public struct GitHubIssues: Sendable {
    /// What GitHub says about a repository to this person.
    public struct Repository: Sendable, Equatable {
        /// `owner/repo`
        public let name: String
        let id: Int
        public let isPrivate: Bool
        public let takesIssues: Bool
        /// GitHub takes files only from people who can push.
        public let takesFiles: Bool

        public init(name: String, id: Int, isPrivate: Bool, takesIssues: Bool, takesFiles: Bool) {
            self.name = name
            self.id = id
            self.isPrivate = isPrivate
            self.takesIssues = takesIssues
            self.takesFiles = takesFiles
        }
    }

    public struct File: Sendable {
        let name, type: String
        let bytes: Data

        public init(name: String, type: String, bytes: Data) {
            self.name = name
            self.type = type
            self.bytes = bytes
        }

        /// Whether GitHub shows this kind of file in an issue. It has other limits for some accounts.
        public var isAccepted: Bool { GitHubIssues.accepts(type, size: bytes.count) }
    }

    private static let api = URL(string: "https://api.github.com/")!
    private static let uploads = URL(string: "https://uploads.github.com/")!
    private static let images: Set = ["image/png", "image/jpeg", "image/gif", "image/webp", "image/svg+xml"]
    private static let videos: Set = ["video/mp4", "video/quicktime", "video/webm"]

    /// The account’s name on GitHub.
    public let person: String
    private let connection: Connection

    /// - Parameter token: From a tool that the person signed in with, such as `gh`. This keeps it in memory only.
    public init(person: String, token: String, using connection: Connection = .direct) throws {
        self.person = person
        let named = Connection { request in
            var request = request
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            return try await connection.perform(request)
        }
        self.connection = try [Self.api, Self.uploads].reduce(named) {
            $0.signedIn(try SignIn(resource: $1, person: person, borrowing: token))
        }
    }

    public static func accepts(_ type: String, size: Int) -> Bool {
        images.contains(type) && size <= 10_000_000 || videos.contains(type) && size <= 100_000_000
    }

    /// Whether an address from ``Delivery/report`` is an issue on GitHub.
    public static func owns(_ address: URL) -> Bool { repository(of: address) != nil }

    /// The `owner/repo` of an issue’s address.
    public static func repository(of address: URL) -> String? {
        let parts = address.path.split(separator: "/")
        guard covers(api, address), address.query == nil, parts.count == 5, parts[0] == "repos", parts[3] == "issues",
              Int(parts[4]) != nil else { return nil }
        return parts[1...2].joined(separator: "/")
    }

    private struct Issue: Decodable {
        struct User: Decodable { let login: String }
        let number: Int
        let html_url, state, created_at, title: String
        let state_reason, body: String?

        var status: String {
            switch (state, state_reason) {
            case ("open", _): "Open"
            case (_, "not_planned"): "Closed as not planned"
            case (_, "duplicate"): "Closed as duplicate"
            default: "Closed"
            }
        }
    }

    private struct Comment: Decodable {
        let id: Int
        let html_url, created_at: String
        let body: String?
        let user: Issue.User?
    }

    private func read<Answer: Decodable>(_ path: String, _ query: [String: String] = [:],
                                         sending value: [String: String]? = nil) async throws -> Answer {
        var parts = URLComponents(url: Self.api.appendingPathComponent(path), resolvingAgainstBaseURL: true)!
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        let body = try value.map { try JSONEncoder().encode($0) }
        let data = try await connection.request(value == nil ? "GET" : "POST", parts.url!, type: body.map { _ in "application/json" }, body: body)
        return try JSONDecoder().decode(Answer.self, from: data)
    }

    /// Look up a repository. This says nothing about the report.
    public func repository(_ name: String) async throws -> Repository {
        struct Answer: Decodable {
            struct Permissions: Decodable { let push: Bool? }
            let id: Int
            let `private`: Bool
            let has_issues, archived: Bool?
            let permissions: Permissions?
        }
        let answer: Answer = try await read("repos/" + name)
        return Repository(name: name, id: answer.id, isPrivate: answer.private,
                          takesIssues: answer.has_issues != false && answer.archived != true,
                          takesFiles: answer.permissions?.push == true)
    }

    /// Open an issue. Doing it again with the same ID finds the first one instead of opening another.
    ///
    /// - Parameter body: Makes the text, once the files have their addresses on GitHub.
    public func open(_ id: UUID, title: String, files: [File], in repository: Repository,
                     body: ([String: URL]) throws -> String) async throws -> Delivery {
        let path = "repos/\(repository.name)/issues"
        let mine: [Issue] = try await read(path, ["creator": person, "state": "all", "per_page": "30"])
        if let issue = mine.first(where: { Self.mark(in: $0.body) == id }) { return delivery(of: issue, in: repository.name) }
        let links = try await attach(files, to: repository)
        let issue: Issue = try await read(path, sending: ["title": title, "body": Self.marked(try body(links), id)])
        return delivery(of: issue, in: repository.name)
    }

    private func delivery(of issue: Issue, in repository: String) -> Delivery {
        Delivery(ref: "\(repository)#\(issue.number)", page: Self.page(issue.html_url),
                 report: Self.api.appendingPathComponent("repos/\(repository)/issues/\(issue.number)"))
    }

    /// Add a comment to an issue. Doing it again with the same ID finds the first one.
    public func reply(_ id: UUID, files: [File], to address: URL, body: ([String: URL]) throws -> String) async throws -> Delivery {
        guard let name = Self.repository(of: address) else { throw InvalidReport("This isn’t an issue on GitHub.") }
        let path = Self.path(address) + "/comments"
        if try await comments(path).contains(where: { Self.mark(in: $0.body) == id }) { return Delivery(report: address) }
        let links = files.isEmpty ? [:] : try await attach(files, to: repository(name))
        let _: Comment = try await read(path, sending: ["body": Self.marked(try body(links), id)])
        return Delivery(report: address)
    }

    /// The issue and its comments, in the form that other trackers use.
    public func report(_ address: URL) async throws -> TrackedReport {
        guard let name = Self.repository(of: address) else { throw InvalidReport("This isn’t an issue on GitHub.") }
        let path = Self.path(address)
        let issue: Issue = try await read(path)
        let messages = try await comments(path + "/comments").map { comment in
            let own = comment.user.map { $0.login.caseInsensitiveCompare(person) == .orderedSame } ?? false
            return TrackedReport.Message(id: Self.mark(in: comment.body)?.uuidString.lowercased() ?? String(comment.id), time: comment.created_at,
                                         from: own ? "reporter" : "team", text: Self.unmarked(comment.body ?? ""),
                                         author: comment.user?.login)
        }
        return TrackedReport(report: address.absoluteString, received: issue.created_at, ref: "\(name)#\(issue.number)",
                             page: Self.page(issue.html_url)?.absoluteString, subject: issue.title, status: issue.status, messages: messages)
    }

    private func comments(_ path: String) async throws -> [Comment] {
        var all = [Comment]()
        // Long conversations are rare here. This stops before one becomes a burden.
        for page in 1...20 {
            let some: [Comment] = try await read(path, ["per_page": "50", "page": String(page)])
            all += some
            if some.count < 50 { break }
        }
        return all
    }

    private func attach(_ files: [File], to repository: Repository) async throws -> [String: URL] {
        guard !files.isEmpty else { return [:] }
        guard repository.takesFiles else { throw InvalidReport("GitHub takes files only from people who can push to \(repository.name).") }
        struct Answer: Decodable { let url: String }
        var links = [String: URL]()
        for file in files {
            guard file.isAccepted else { throw InvalidReport("GitHub can’t take \(file.name).") }
            var parts = URLComponents(url: Self.uploads.appendingPathComponent("user-attachments/assets"), resolvingAgainstBaseURL: true)!
            // The `gh` tool uploads the same way.
            parts.percentEncodedQuery = form([("content_type", file.type), ("name", file.name), ("repository_id", String(repository.id))])
            let data = try await connection.request("POST", parts.url!, type: "application/octet-stream", body: file.bytes)
            guard let link = Self.page(try JSONDecoder().decode(Answer.self, from: data).url) else {
                throw InvalidReport("GitHub didn’t say where it put \(file.name).")
            }
            links[file.name] = link
        }
        return links
    }

    /// Markdown that shows a file from ``open(_:title:files:in:body:)``.
    public static func markdown(_ name: String, type: String, at link: URL) -> String {
        // GitHub turns the address of a video into a player.
        guard images.contains(type) else { return link.absoluteString }
        let words = name.map { #"\[]*_`<>&"#.contains($0) ? "\\\($0)" : String($0) }.joined()
        return "![\(words)](\(link.absoluteString))"
    }

    /// The details that someone reading an issue or an email needs. The tool that made the report stays out.
    public static func details(_ fields: [String: String]) -> String {
        [("From", "from"), ("App", "app"), ("Version", "version"), ("Security", "security")]
            .compactMap { label, name in fields[name].map { "\(label): \($0)" } }.joined(separator: "\n")
    }

    /// The first words of a message, for a report without a subject.
    public static func title(_ message: String) -> String {
        let lines = message.split(whereSeparator: \.isNewline)
        guard let line = lines.first(where: { !$0.allSatisfy(\.isWhitespace) }) else { return "Feedback" }
        let words = line.split(whereSeparator: \.isWhitespace)
        var result = String(words[0].prefix(60))
        for word in words.dropFirst() {
            guard result.count + word.count < 60 else { return result + "…" }
            result += " " + word
        }
        return result.count < words[0].count ? result + "…" : result
    }

    private static func path(_ address: URL) -> String { String(address.path.dropFirst()) }

    private static func page(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host == "github.com" else { return nil }
        return url
    }

    // GitHub has no way to recognize a retry, so each text ends with a comment that it doesn’t show.
    private static let mark = #"\s*<!-- ufb:([0-9A-Fa-f-]{36}) -->\s*\z"#

    private static func marked(_ text: String, _ id: UUID) -> String {
        [text, "<!-- ufb:\(id.uuidString.lowercased()) -->"].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func mark(in text: String?) -> UUID? {
        guard let text, let found = text.range(of: mark, options: .regularExpression) else { return nil }
        return text[found].range(of: #"[0-9A-Fa-f-]{36}"#, options: .regularExpression).flatMap { UUID(uuidString: String(text[$0])) }
    }

    private static func unmarked(_ text: String) -> String {
        text.range(of: mark, options: .regularExpression).map { String(text[..<$0.lowerBound]) } ?? text
    }
}
