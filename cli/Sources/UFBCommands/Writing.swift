import ArgumentParser
import Foundation
import UFB

/// The parts of a report that a command line can give.
struct Details: ParsableArguments {
    @Option(help: ArgumentHelp("One line that sums up the report.", valueName: "text"))
    var subject: String?
    @Option(help: ArgumentHelp("What you call yourself.", valueName: "name"))
    var from: String?
    @Option(help: ArgumentHelp("App the report is about.", valueName: "name"))
    var app: String?
    @Option(help: ArgumentHelp("Version of that app.", valueName: "version"))
    var version: String?
    @Option(help: ArgumentHelp("Another detail. Repeat it for more.", valueName: "name=value"))
    var field: [String] = []
    @Flag(help: "Include this computer’s system and architecture.")
    var system = false

    func validate() throws {
        guard version == nil || app != nil else { throw ValidationError("--version goes with --app.") }
        _ = try fields()
    }

    func fields() throws -> [String: String] {
        var fields = [String: String]()
        fields["subject"] = subject
        fields["from"] = from
        fields["app"] = app
        fields["version"] = version
        for entry in field {
            let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, !parts[0].isEmpty, !["id", "ufb", "files"].contains(parts[0]) else {
                throw ValidationError("Use --field name=value with a name other than id, ufb or files.")
            }
            fields[parts[0]] = parts[1]
        }
        return fields
    }

    var isEmpty: Bool { subject == nil && from == nil && app == nil && version == nil && field.isEmpty && !system }
}

/// The ID that makes a retry safe.
struct Retry: ParsableArguments {
    @Option(help: ArgumentHelp("ID that an earlier try printed. Use it with the same content, so the report can’t arrive twice.", valueName: "id"))
    var id: String?

    func uuid() throws -> UUID {
        guard let id else { return UUID() }
        guard let uuid = UUID(uuidString: id) else { throw Problem("“\(id)” isn’t an ID that this command printed.") }
        return uuid
    }
}

/// A report that a command wrote.
struct Writing {
    static let capacity = 128 << 20
    let report: Report

    init(id: UUID = UUID(), message: String?, details: Details? = nil, files paths: [String]) throws {
        var message = message ?? ""
        if message == "-" { message = String(decoding: try FileHandle.standardInput.readToEnd() ?? Data(), as: UTF8.self) }
        var fields = try details?.fields() ?? [:]
        fields["via"] = fields["via"] ?? CommandHost.current.via
        var files = [String: Data](), room = Self.capacity
        for (path, name) in zip(paths, Report.attachmentPaths(paths.map { URL(fileURLWithPath: $0).lastPathComponent })) {
            let data = try Self.read(path, room: room)
            files[name] = data
            room -= data.count
        }
        if details?.system == true { files["data/system.json"] = try Self.system() }
        report = try Report(id: id, message: message, fields: fields, files: files)
    }

    static func read(_ path: String, room: Int = capacity) throws -> Data {
        let url = URL(fileURLWithPath: path)
        let info = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        guard info[.type] as? FileAttributeType == .typeRegular else { throw Problem("“\(path)” isn’t a file.") }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: room + 1) ?? Data()
        guard !data.isEmpty else { throw Problem("“\(path)” is empty.") }
        guard data.count <= room else { throw Problem("Choose files totaling at most 128 MiB.") }
        return data
    }

    private static func system() throws -> Data {
        #if os(macOS)
        let system = "macOS"
        #elseif os(Linux)
        let system = "Linux"
        #else
        let system = "other"
        #endif
        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "other"
        #endif
        return try JSONSerialization.data(withJSONObject: ["os": system, "arch": arch], options: [.prettyPrinted, .sortedKeys])
    }
}
