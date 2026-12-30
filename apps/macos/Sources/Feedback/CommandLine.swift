import Foundation
@_spi(Apps) import UFB
@_spi(Apps) import UFBUI

/// Starts the app, or runs one of its commands without a window.
///
/// macOS lets only an app prove itself to a tracker, so these commands belong to the app’s own executable.
/// They write and send a report with the same code as the composer. They leave its drafts and history alone.
@main
enum Launch {
    @MainActor static func main() {
        let arguments = Array(ProcessInfo.processInfo.arguments.dropFirst())
        guard let name = arguments.first, let command = FeedbackCommand.Name(rawValue: name) else { return FeedbackApp.main() }
        Task {
            do {
                let answer = try await FeedbackCommand(command, Array(arguments.dropFirst())).run()
                print(String(decoding: try JSONSerialization.data(withJSONObject: answer, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                             as: UTF8.self))
                exit(0)
            } catch {
                let detail = (error as? RefusedReport)?.detail.map { " It says: \($0)" } ?? ""
                FileHandle.standardError.write(Data((error.localizedDescription + detail + "\n").utf8))
                exit(1)
            }
        }
        dispatchMain()
    }
}

struct FeedbackCommand {
    enum Name: String { case send, reply, reports, read, help }

    static let usage = """
        Feedback send [--to PLACE] [--subject TEXT] [--from NAME] [--app NAME [--version VERSION]] [--id ID] [--message TEXT|-] [FILE ...]
        Feedback reports [--to PLACE]
        Feedback read [--to PLACE] ADDRESS
        Feedback reply [--to PLACE] [--id ID] [--message TEXT|-] ADDRESS [FILE ...]

        PLACE is owner/repo on GitHub, a tracker’s address for devices, which ends in a slash, or a port on this Mac. Without it, feedback goes where the installed app sends it.
        GitHub knows you as the account in gh. Add --public to write where anyone can read it.
        After an error, use the same ID and content again, so the report can’t arrive twice.
        """

    private static let flags: [Name: Set<String>] = [
        .send: ["to", "subject", "from", "app", "version", "id", "message", "public"], .reply: ["to", "id", "message", "public"], .reports: ["to"], .read: ["to"], .help: [],
    ]

    let name: Name
    private(set) var options: [String: String] = [:]
    private(set) var values: [String] = []

    init(_ name: Name, _ arguments: [String]) throws {
        self.name = name
        var rest = arguments[...]
        while let next = rest.popFirst() {
            if next == "--" {
                values += rest
                break
            }
            guard next.hasPrefix("-"), next != "-" else {
                values.append(next)
                continue
            }
            let parts = next.drop { $0 == "-" }.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let flag = parts.first ?? ""
            if flag == "help" || next == "-h" { throw Problem(Self.usage) }
            guard Self.flags[name]!.contains(flag), options[flag] == nil else { throw Problem("Unknown or repeated flag \(next).\n\n" + Self.usage) }
            // Someone who writes --public=no doesn’t want it public.
            guard flag != "public" || parts.count == 1 else { throw Problem("--public takes no value.") }
            guard let value = parts.count > 1 ? parts[1] : flag == "public" ? "yes" : rest.popFirst() else { throw Problem("\(next) needs a value.") }
            options[flag] = value
        }
        let fits = switch name {
        case .send: true
        case .reply: !values.isEmpty
        case .read: values.count == 1
        case .reports, .help: values.isEmpty
        }
        guard fits, options["version"] == nil || options["app"] != nil else { throw Problem(Self.usage) }
    }

    /// Where a command goes, and how it gets there.
    struct Place {
        let endpoint: URL
        let connection: Connection

        /// - Parameter tracker: Makes a tracker of an address, for tests.
        init(_ text: String, connection: Connection = .direct, tracker: (String) -> Tracker? = { Tracker($0) }) throws {
            if let url = LocalReceiver.endpoint(port: text) {
                (endpoint, self.connection) = (url, connection)
            } else if let tracker = tracker(text) {
                (endpoint, self.connection) = (tracker.resource, tracker.connection)
            } else {
                throw Problem("“\(text)” isn’t a tracker’s address for devices or a port on this Mac.")
            }
        }

        var site: Site {
            get async throws {
                LocalReceiver.isLocal(endpoint) ? try await Site.find(endpoint.absoluteString, using: connection)
                    : try await Site.find(in: endpoint, using: connection)
            }
        }

        /// The address of a report that this place has.
        func report(_ text: String) throws -> URL {
            guard let url = URL(string: text), LocalReceiver.owns(url, at: endpoint), Site.covers(endpoint, url) else {
                throw Problem("That report isn’t at \(endpoint.absoluteString).")
            }
            return url
        }
    }

    /// Where the login job tells the installed app to send.
    static func installedPlace(_ job: URL = .homeDirectory.appendingPathComponent("Library/LaunchAgents/com.fulbloom.ufb.composer.plist")) -> String? {
        guard let data = try? Data(contentsOf: job),
              let settings = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let arguments = settings["ProgramArguments"] as? [String] else { return nil }
        for flag in ["-UFBTracker", "-UFBPort"] {
            if let index = arguments.firstIndex(of: flag), index + 1 < arguments.count { return arguments[index + 1] }
        }
        return nil
    }

    func run() async throws -> [String: Any] {
        if name == .help { throw Problem(Self.usage) }
        if let match = repository { return try await run(on: match, as: .tool()) }
        guard let place = options["to"] ?? Self.installedPlace() else {
            throw Problem("Say where feedback goes with --to.")
        }
        return try await run(at: Place(place))
    }

    func run(at place: Place) async throws -> [String: Any] {
        switch name {
        case .help: return [:]
        case .send:
            let reviewed = try review(values)
            announce(reviewed, to: place.endpoint.absoluteString)
            return try await delivered(reviewed) { try await reviewed.send(to: place.endpoint, using: place.connection) { _ in } }
        case .reply:
            let question = Question(report: UUID(), address: try place.report(values[0]), title: "", text: "")
            let reviewed = try review(Array(values.dropFirst()))
            announce(reviewed, to: values[0])
            return try await delivered(reviewed) { try await reviewed.answer(question, using: place.connection) { _ in } }
        case .read:
            return describe(try await place.connection.report(place.report(values[0])))
        case .reports:
            guard var next = try await place.site.reports else { throw Problem("This place doesn’t let you follow reports.") }
            var all = [[String: Any]]()
            while true {
                let page = try await place.connection.reports(next)
                all += page.reports.map(describe)
                guard let more = page.next, !page.reports.isEmpty else { return ["reports": all] }
                next = more
            }
        }
    }

    private func announce(_ reviewed: ReviewedDraft, to place: String) {
        FileHandle.standardError.write(Data("Sending \(reviewed.report.id.uuidString.lowercased()) to \(place)\n".utf8))
    }

    private func review(_ files: [String]) throws -> ReviewedDraft {
        let reviewed = try draft(files).review()
        guard let text = options["id"] else { return reviewed }
        guard let id = UUID(uuidString: text) else { throw Problem("“\(text)” isn’t an ID that this command printed.") }
        return ReviewedDraft(draft: reviewed.draft, report: try reviewed.draft.written(id: id, fields: reviewed.draft.fields))
    }

    private func draft(_ files: [String]) throws -> Draft {
        var draft = Draft()
        draft.message = options["message"] ?? ""
        if draft.message == "-" {
            draft.message = String(decoding: try FileHandle.standardInput.readToEnd() ?? Data(), as: UTF8.self)
        }
        draft.title = options["subject"].map { FeedbackTitle(text: $0) }
        draft.from = options["from"]
        draft.app = options["app"].map { SelectedApp(name: $0, version: options["version"]) }
        try draft.add(files.map { URL(fileURLWithPath: $0) })
        return draft
    }

    private func delivered(_ reviewed: ReviewedDraft, by send: () async throws -> Delivery) async throws -> [String: Any] {
        let delivery = try await send()
        return ["id": reviewed.report.id.uuidString.lowercased(), "ref": delivery.ref, "page": delivery.page?.absoluteString,
                "report": delivery.report?.absoluteString].compactMapValues { $0 }
    }

    private func describe(_ report: TrackedReport) -> [String: Any] {
        let messages = report.messages?.map { message -> [String: Any] in
            ["id": message.id, "time": message.time, "from": message.from, "text": message.text].compactMapValues { $0 }
        }
        let parts: [String: Any?] = ["report": report.report, "received": report.received, "id": report.id, "ref": report.ref,
                                     "page": report.page, "subject": report.subject, "status": report.status,
                                     "needsReply": report.needsReply, "missing": report.missing, "messages": messages]
        return parts.compactMapValues { $0 }
    }
}

extension FeedbackCommand {
    /// The repository on GitHub, if a command is about one.
    var repository: DestinationMatch? {
        if name == .read || name == .reply, let address = URL(string: values[0]), let found = GitHubIssues.repository(of: address) {
            return DestinationPlugin.github.matches(found).first
        }
        return options["to"].flatMap { DestinationPlugin.github.matches($0).first }
    }

    /// Never opens GitHub’s page. What the app can’t do as the account fails here.
    @MainActor func run(on match: DestinationMatch, as account: GitHubAccount) async throws -> [String: Any] {
        do {
            switch name {
            case .help, .reports: throw Problem("GitHub lists your issues. Use read with the address of one.")
            case .read: return describe(try await account.report(address(), using: .direct))
            case .send:
                let reviewed = try review(values)
                return try await send(reviewed, to: match, answering: nil, as: account)
            case .reply:
                let question = Question(report: UUID(), address: try address(), title: "", text: "")
                return try await send(review(Array(values.dropFirst())), to: match, answering: question, as: account)
            }
        } catch { throw Problem.gitHub(error, at: match.name) }
    }

    private func address() throws -> URL {
        guard let url = URL(string: values[0]), GitHubIssues.owns(url) else {
            throw Problem("Use the report address that send printed.")
        }
        return url
    }

    @MainActor private func send(_ reviewed: ReviewedDraft, to match: DestinationMatch, answering question: Question?,
                                 as account: GitHubAccount) async throws -> [String: Any] {
        let repository = try await account.look(up: match.name)
        guard repository.isPrivate || options["public"] != nil else {
            throw Problem("Anyone can read \(match.name). Add --public to send there anyway.")
        }
        guard question != nil || repository.takesIssues else { throw Problem("\(match.name) doesn’t take issues.") }
        guard account.takes(reviewed.draft.files, in: match.name) else {
            throw Problem("GitHub can’t take these files in \(match.name) from this account.")
        }
        announce(reviewed, to: match.name)
        return try await delivered(reviewed) { try await reviewed.send(to: match, answering: question, as: account) }
    }
}
