import ArgumentParser
import Foundation
@_spi(Apps) import UFB

/// Write, send and follow feedback. The `ufb` executable and the Mac app run the same commands.
public struct UFBCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "ufb", abstract: "Write, send and follow feedback.",
        discussion: """
            PLACE is a website, owner/repo on GitHub, a port on this computer, or a tracker’s address for devices, which ends in a slash. \
            Without --to, feedback goes to the place in UFB_URL or, on a Mac, where the installed app sends it.
            """,
        subcommands: [SendCommand.self, ReplyCommand.self, ReportsCommand.self, ReadCommand.self, RemoveCommand.self, PackCommand.self])

    public init() {}

    /// Whether an app was started to run a command and not to open its window.
    public static func accepts(_ arguments: [String]) -> Bool {
        guard let first = arguments.first else { return false }
        return ["help", "--help", "-h"].contains(first) || configuration.subcommands.contains { $0._commandName == first }
    }

    /// Run the command in the arguments, then exit.
    public static func run(_ arguments: [String] = Array(CommandLine.arguments.dropFirst()), as host: CommandHost) async -> Never {
        do {
            try await perform(arguments, as: host)
            leave(0)
        } catch is NeedsApp {
            guard let app = host.app else {
                fail("Only an app can prove itself to this tracker, and the UFB Mac app isn’t installed here. Set UFB_APP to a copy of it.")
            }
            leave(handOver(arguments, to: app))
        } catch let refusal as RefusedReport {
            fail(refusal.localizedDescription + (refusal.detail.map { " It says: \($0)" } ?? ""))
        } catch where exitCode(for: error) == .failure {
            fail(error.localizedDescription)
        } catch {
            exit(withError: error)
        }
    }

    static func perform(_ arguments: [String], as host: CommandHost) async throws {
        try await CommandHost.$current.withValue(host) {
            var command = try parseAsRoot(arguments)
            if var command = command as? AsyncParsableCommand { try await command.run() } else { try command.run() }
        }
    }

    private static func fail(_ message: String) -> Never {
        note(message)
        leave(1)
    }

    /// The app has the same commands, and can do more.
    private static func handOver(_ arguments: [String], to app: URL) -> Int32 {
        let process = Process()
        process.executableURL = app
        process.arguments = arguments
        do { try process.run() } catch { fail("Couldn’t start the UFB Mac app.") }
        process.waitUntilExit()
        return process.terminationStatus
    }
}

struct Destination: ParsableArguments {
    @Option(help: ArgumentHelp("Where the feedback goes.", valueName: "place"))
    var to: String?
}

struct SendCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "send", abstract: "Write a report and send it, or send a finished one.",
        discussion: "Without --message, name one finished .ufb or feedback.md. It goes as it is.")

    @OptionGroup var destination: Destination
    @Option(help: ArgumentHelp("Report text in Markdown, or - for standard input.", valueName: "text"))
    var message: String?
    @OptionGroup var details: Details
    @OptionGroup var retry: Retry
    @Flag(help: "Send to a GitHub repository that anyone can read.")
    var `public` = false
    @Flag(help: "Send a finished report that holds memory or stack dumps, which you reviewed.")
    var reviewedDumps = false
    @Argument(help: "Files to attach.") var files: [String] = []

    func validate() throws {
        guard message != nil || details.isEmpty && retry.id == nil && files.count == 1 else {
            throw ValidationError("Write a report with --message, or name one finished report.")
        }
    }

    func run() async throws {
        let place = try Place.chosen(destination.to)
        guard message != nil else { return try await sendFinished(files[0], to: place) }
        let writing = try Writing(id: retry.uuid(), message: message, details: details, files: files)
        let report = writing.report
        let delivery: Delivery
        if case .repository(let name) = place {
            delivery = try await IssueDesk(name).send(writing, answering: nil, openly: `public`) { announce(report.id, name) }
        } else {
            let (site, target) = try await place.target()
            announce(report.id, describe(site, target))
            delivery = try await place.connection.send(report, to: target)
        }
        try show(delivery, id: report.id)
    }

    private func sendFinished(_ path: String, to place: Place) async throws {
        let finished = try FinishedReport(path, reviewed: reviewedDumps)
        if case .repository = place { throw Problem("GitHub takes a report that you write with --message.") }
        let (site, target) = try await place.target()
        note("Sending to \(describe(site, target))")
        try show(await place.connection.send(finished.data, type: finished.type, to: target))
    }
}

struct ReplyCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "reply", abstract: "Answer the team about a sent report.")

    @OptionGroup var destination: Destination
    @Option(help: ArgumentHelp("Answer in Markdown, or - for standard input.", valueName: "text"))
    var message: String?
    @OptionGroup var retry: Retry
    @Flag(help: "Answer in a GitHub repository that anyone can read.")
    var `public` = false
    @Argument(help: "The report address that send printed.") var address: String
    @Argument(help: "Files to attach.") var files: [String] = []

    func validate() throws {
        guard message != nil || !files.isEmpty else { throw ValidationError("Write an answer with --message, or name a file.") }
    }

    func run() async throws {
        let (place, address) = try Place.holding(address, to: destination.to)
        let writing = try Writing(id: retry.uuid(), message: message, files: files)
        let delivery: Delivery
        if case .repository(let name) = place {
            delivery = try await IssueDesk(name).send(writing, answering: address, openly: `public`) { announce(writing.report.id, name) }
        } else {
            announce(writing.report.id, address.absoluteString)
            delivery = try await place.connection.send(writing.report, to: Site.Destination(url: address, later: true))
        }
        try show(delivery, id: writing.report.id)
    }
}

struct ReadCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "read", abstract: "Print a sent report and its conversation.")
    @OptionGroup var destination: Destination
    @Argument(help: "The report address that send printed.") var address: String

    func run() async throws {
        let (place, address) = try Place.holding(address, to: destination.to)
        if case .repository(let name) = place { return try print(json: describe(await IssueDesk(name).read(address))) }
        try print(json: describe(await place.connection.report(address)))
    }
}

struct ReportsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "reports", abstract: "List the reports you sent.")
    @OptionGroup var destination: Destination

    func run() async throws {
        let place = try Place.chosen(destination.to)
        guard let site = try await place.site() else { throw Problem("GitHub lists your issues. Use read with the address of one.") }
        guard var next = site.reports else { throw Problem("This place doesn’t let you follow reports.") }
        var all = [[String: Any]]()
        while true {
            let page = try await place.connection.reports(next)
            all += page.reports.map(describe)
            guard let more = page.next, !page.reports.isEmpty else { return try print(json: ["reports": all]) }
            next = more
        }
    }
}

struct RemoveCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "remove", abstract: "Remove a sent report from its tracker.")
    @OptionGroup var destination: Destination
    @Argument(help: "The report address that send printed.") var address: String

    func run() async throws {
        let (place, address) = try Place.holding(address, to: destination.to)
        if case .repository = place { throw Problem("GitHub keeps issues. Close or delete it there.") }
        try await place.connection.remove(address)
    }
}

struct PackCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pack", abstract: "Write a report to a file. Nothing is sent.")
    @Option(help: ArgumentHelp("Report text in Markdown, or - for standard input.", valueName: "text"))
    var message: String?
    @OptionGroup var details: Details
    @Argument(help: "The new .ufb file. An existing one is never replaced.") var output: String
    @Argument(help: "Files to attach.") var files: [String] = []

    func run() throws {
        let archive = try Writing(message: message, details: details, files: files).report.archive()
        let created = open(output, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard created >= 0 else { throw Problem("Couldn’t create “\(output)”: \(String(cString: strerror(errno))).") }
        let handle = FileHandle(fileDescriptor: created, closeOnDealloc: true)
        do { try handle.write(contentsOf: archive) } catch {
            try? FileManager.default.removeItem(atPath: output)
            throw error
        }
    }
}

/// A report from a file. The receiver checks it.
struct FinishedReport {
    let data: Data
    let type: String

    init(_ path: String, reviewed: Bool) throws {
        data = try Writing.read(path)
        if ["md", "markdown"].contains((path as NSString).pathExtension.lowercased()) {
            type = "text/markdown"
        } else if data.starts(with: [0x50, 0x4b, 0x03, 0x04]) {
            type = "application/zip"
        } else {
            throw Problem("“\(path)” isn’t a finished report. Use --message to write one and attach this file.")
        }
        // A ZIP names its files in plain bytes.
        let dumps = ["data/go-core.bin", "data/go-goroutines.txt"]
        guard reviewed || type == "text/markdown" || !dumps.contains(where: { data.range(of: Data($0.utf8)) != nil }) else {
            throw Problem("Review the dumps in this report and its destination before sending, then pass --reviewed-dumps.")
        }
    }
}

extension Place {
    func target() async throws -> (Site, Site.Destination) {
        guard let site = try await site() else { throw Problem("GitHub takes issues.") }
        guard let target = site.send else { throw Problem("This site only takes feedback by email, at \(site.email ?? "an unknown address").") }
        return (site, target)
    }
}

/// Who gets a report, and who can read it there.
private func describe(_ site: Site, _ target: Site.Destination) -> String {
    let place = site.name.map { "“\($0)” at \(target.url.absoluteString)" } ?? target.url.absoluteString
    switch site.visibility {
    case .public: return place + ", where anyone can read it"
    case .private: return place + ", which says it keeps reports private"
    case nil: return place + ", which doesn’t say who can read it"
    }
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

// Inside a command, `exit` is another method.
private func leave(_ status: Int32) -> Never { exit(status) }

private func announce(_ id: UUID, _ place: String) { note("Sending \(id.uuidString.lowercased()) to \(place)") }

private func note(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

private func show(_ delivery: Delivery, id: UUID? = nil) throws {
    try print(json: ["id": id?.uuidString.lowercased(), "ref": delivery.ref, "page": delivery.page?.absoluteString,
                     "report": delivery.report?.absoluteString].compactMapValues { $0 })
    guard delivery.missing.isEmpty else { throw Problem("The receiver hasn’t confirmed all files.") }
}

private func print(json value: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    Swift.print(String(decoding: data, as: UTF8.self))
}
