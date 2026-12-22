import Foundation

/// A report that breaks the spec or can't be sent to a site.
public struct InvalidReport: LocalizedError, Equatable {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Feedback to save or send, as [the spec](https://ufb.brandonbloom.name/sink.html) describes.
///
/// Show the message, fields and file paths to the person before sending. Create a new
/// report after an edit. Keep an unchanged one, or its ID, so that sending it can be retried.
public struct Report: Sendable, Equatable {
    /// Edition of the spec that these reports follow.
    public static let edition = "2026.12.22"
    static let markdownName = "feedback.md"

    /// Identifies this report, so that sending it twice counts once.
    public let id: UUID
    /// What the person wrote, in Markdown.
    public let message: String
    /// Details by name, such as subject, app and version.
    public let fields: [String: String]
    /// Contents by path, such as attachments/Screenshot.png.
    public let files: [String: Data]
    /// The exact feedback.md.
    public let markdown: String
    /// Paths of files that will follow.
    let later: Set<String>

    /// Write a report on this device. Nothing is sent.
    ///
    /// - Parameters:
    ///   - message: Markdown. Use ``place(_:label:)`` to show a file between paragraphs.
    ///   - fields: Details to include. Empty ones are left out.
    ///   - files: Contents by path. Get the paths of files that the person attached from
    ///     ``attachmentPaths(_:)``. A file that answers a named request goes in data, such
    ///     as data/system.json.
    public init(id: UUID = UUID(), message: String = "", fields: [String: String] = [:],
                files: [String: Data] = [:]) throws {
        try self.init(id: id, message: message, fields: fields, files: files, later: [:])
    }

    private init(id: UUID, message: String, fields: [String: String], files: [String: Data],
                 later: [String: Data]) throws {
        guard Set(fields.keys).isDisjoint(with: ["ufb", "id", "files"]) else {
            throw InvalidReport("The fields ufb, id and files are filled in for you.")
        }
        let paths = Array(files.keys) + Array(later.keys)
        try checkPaths(paths)
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
              paths.contains(where: { $0.hasPrefix("attachments/") || $0.hasPrefix("data/") }) else {
            throw InvalidReport("Add a message or a file.")
        }
        self.id = id
        self.message = message
        self.fields = fields.filter { !$0.value.isEmpty }
        self.files = files
        self.later = Set(later.keys)
        markdown = Self.frontMatter(id: id, fields: self.fields, later: later) + message
    }

    /// Return a ZIP to save with a .ufb extension. It is unencrypted and assembled in memory.
    public func archive() throws -> Data {
        let size = files.reduce(markdown.utf8.count) { $0 + $1.value.count }
        guard files.count < 10_000, size < 1 << 31 else { throw InvalidReport("The report is too large.") }
        var zip = StoredZIP()
        zip.add(Self.markdownName, Data(markdown.utf8))
        for (path, data) in files.sorted(by: { $0.key < $1.key }) { zip.add(path, data) }
        return zip.finish()
    }

    /// Leave every file out and mark it to follow. The result is the same each time.
    func withoutFiles() throws -> Report {
        try Report(id: id, message: message, fields: fields, files: [:], later: files)
    }

    /// Choose where attached files go, in the same order as their names.
    ///
    /// A name changes only where some system can't store it, or where two are the same.
    public static func attachmentPaths(_ names: [String]) -> [String] {
        var taken = Set<String>()
        return names.map { original in
            var name = safeName(original)
            let (stem, dotted) = splitExtension(name)
            var n = 2
            while !taken.insert(fold(name)).inserted {
                let end = " (\(n))" + dotted
                name = shorten(stem, 255 - end.utf8.count) + end
                n += 1
            }
            return "attachments/" + name
        }
    }

    /// Return the line that shows a file in the message. Put an empty line before and after it.
    ///
    /// A picture is recognized by its extension.
    public static func place(_ path: String, label: String? = nil) -> String {
        var text = ""
        for scalar in (label ?? String(path.split(separator: "/").last ?? "")).unicodeScalars {
            if "\\[]".unicodeScalars.contains(scalar) { text += "\\" }
            text.unicodeScalars.append(CharacterSet.newlines.contains(scalar) ? " " : scalar)
        }
        let target = path.replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "&", with: "%26")
        let pictures = ["png", "jpg", "jpeg", "gif", "webp", "heic", "avif", "svg"]
        let picture = pictures.contains((path as NSString).pathExtension.lowercased())
        return "\(picture ? "!" : "")[\(text)](<\(target)>)"
    }

    private static func frontMatter(id: UUID, fields: [String: String], later: [String: Data]) -> String {
        let order = ["time", "subject", "app", "version", "url", "reply", "platform", "os", "browser", "device", "via"]
        func rank(_ name: String) -> Int { order.firstIndex(of: name) ?? order.count }
        var lines = ["---", "ufb: \(quote(edition))", "id: \(quote(id.uuidString.lowercased()))"]
        for (name, value) in fields.sorted(by: { (rank($0.key), $0.key) < (rank($1.key), $1.key) }) {
            let plain = name.range(of: #"\A[A-Za-z][A-Za-z0-9_-]*\z"#, options: .regularExpression) != nil
            lines.append("\(plain ? name : quote(name)): \(quote(value))")
        }
        if !later.isEmpty { lines.append("files:") }
        for (path, data) in later.sorted(by: { $0.key < $1.key }) {
            lines += ["  - path: \(quote(path))", "    later: \"true\"",
                      "    sha256: \(quote(Artifact.digest(data)))", "    size: \"\(data.count)\""]
        }
        return lines.joined(separator: "\n") + "\n---\n"
    }
}

/// Write text the way both JSON and YAML read it.
private func quote(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x22, 0x5c: result += "\\\(scalar)"
        case 0x0a: result += "\\n"
        case 0..<0x20, 0x7f...0x9f, 0x2028, 0x2029, 0xfeff, 0xfffe, 0xffff:
            result += String(format: "\\u%04x", scalar.value)
        default: result.unicodeScalars.append(scalar)
        }
    }
    return result + "\""
}

private func safeName(_ input: String) -> String {
    var name = ""
    for scalar in input.unicodeScalars {
        let unsafe = scalar.value < 0x20 || (0x7f...0x9f).contains(scalar.value) ||
            "/\\<>:\"|?*".unicodeScalars.contains(scalar)
        name.unicodeScalars.append(unsafe ? "-" : scalar)
    }
    name = trimEnd(name.replacingOccurrences(of: #"\A\.+"#, with: "", options: .regularExpression))
    if name.isEmpty { name = "file" }
    // Windows reserves these names whatever the extension.
    if name.range(of: #"\A(con|prn|aux|nul|(com|lpt)[0-9¹²³])(\.|\z)"#,
                  options: [.regularExpression, .caseInsensitive]) != nil { name = "_" + name }
    if name.utf8.count > 255 {
        var (stem, dotted) = splitExtension(name)
        if dotted.utf8.count > 31 { (stem, dotted) = (name, "") }
        name = shorten(stem, 255 - dotted.utf8.count) + dotted
    }
    return trimEnd(name)
}

private func trimEnd(_ name: String) -> String {
    name.replacingOccurrences(of: #"[. ]+\z"#, with: "", options: .regularExpression)
}

private func splitExtension(_ name: String) -> (stem: String, dotted: String) {
    let text = name.unicodeScalars
    guard let dot = text.lastIndex(of: "."), dot > text.startIndex else { return (name, "") }
    return (String(text[..<dot]), String(text[dot...]))
}

/// Cut text to a number of bytes without splitting a character.
private func shorten(_ text: String, _ limit: Int) -> String {
    var result = "", size = 0
    for character in text {
        size += character.utf8.count
        if size > limit { break }
        result.append(character)
    }
    return result
}

/// Two paths with the same folded form can't be stored side by side everywhere.
private func fold(_ path: String) -> String {
    path.precomposedStringWithCanonicalMapping.lowercased().uppercased().lowercased()
}

private func checkPaths(_ paths: [String]) throws {
    var seen: Set = [Report.markdownName]
    for path in paths {
        let parts = path.components(separatedBy: "/")
        guard !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f || $0 == "\\" }),
              parts.allSatisfy({ !["", ".", ".."].contains($0) && $0.utf8.count <= 255 }) else {
            throw InvalidReport("“\(path)” isn’t a safe path.")
        }
        guard !["attachments", "data"].contains(parts[0]) || parts.count == 2 else {
            throw InvalidReport("“\(path)” must be directly inside its folder.")
        }
        guard seen.insert(fold(path)).inserted else { throw InvalidReport("“\(path)” matches another name.") }
    }
    for path in paths {
        var parts = fold(path).components(separatedBy: "/")
        while parts.popLast() != nil, !parts.isEmpty {
            guard !seen.contains(parts.joined(separator: "/")) else {
                throw InvalidReport("“\(path)” uses a file as a folder.")
            }
        }
    }
}
