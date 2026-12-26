import Foundation
@_spi(Apps) import UFB
@_spi(Apps) import UFBUI

/// Feedback as an ordinary email. The person who gets it needs no account, app or special file.
/// An issue on GitHub has the same words. See ``Handover``.
struct EmailMessage: Identifiable, Sendable {
    struct File: Sendable {
        let name, type: String
        let bytes: Data
    }

    static let mention = "Sent with UFB: https://ufb.brandonbloom.name/"
    // The person's choice for every later email. Turning it off once keeps it off.
    static let mentionKey = "mentionUFB"
    static let addressNote = "They’ll see your email address, like any email."

    let id = UUID()
    /// An email address, or a repository.
    let to, subject, body: String
    let files: [File]

    /// - Parameters:
    ///   - fields: The report’s fields. The tool that made it stays out of the email.
    ///   - signature: The last lines, if the person wants any.
    ///   - links: Where GitHub keeps each file, by name. Then the text shows the files.
    init(to: String, draft: some MessageDraft, fields: [String: String], signature: String?, links: [String: URL] = [:]) {
        self.to = to
        // Mail apps save attachments by name, so two files can’t share one.
        let names = draft.paths.mapValues { String($0.dropFirst("attachments/".count)) }
        files = draft.files.map { File(name: names[$0.id]!, type: $0.info.mediaType, bytes: $0.bytes) }
        let document = draft.document
        func reference(_ file: File) -> String {
            links[file.name].map { GitHubIssues.markdown(file.name, type: file.type, at: $0) } ?? "[\(file.name)]"
        }
        let shown = Dictionary(uniqueKeysWithValues: zip(draft.files.map(\.id), files.map(reference)))
        var parts = [document.opening]
        for block in document.blocks { parts += [shown[block.id]!, block.text] }
        if !links.isEmpty { parts += draft.files.filter { !document.contains($0.id) }.map { shown[$0.id]! } }
        let notes = draft.files.flatMap { file in
            draft.notes.filter { $0.file == file.id }.map { Self.line($0, on: names[file.id]!) }
        }
        parts.append(notes.joined(separator: "\n"))
        let details = [("From", fields["from"]), ("App", fields["app"]), ("Version", fields["version"]), ("Security", fields["security"])]
        parts.append(details.compactMap { label, value in value.map { "\(label): \($0)" } }.joined(separator: "\n"))
        if let signature { parts.append(signature) }
        body = parts.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n\n")
        subject = fields["subject"] ?? Self.firstWords(MessageDocument.words(draft.message)) ?? "Feedback"
    }

    /// One ASCII mailbox with no display name or header syntax, matching web/mail.js.
    static func address(_ text: String) -> String? {
        DestinationPlugin.email.matches(text).first?.name
    }

    private static func firstWords(_ message: String) -> String? {
        let lines = message.split(whereSeparator: \.isNewline)
        guard let line = lines.first(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
        let words = line.split(whereSeparator: \.isWhitespace)
        var result = String(words[0].prefix(60))
        for word in words.dropFirst() {
            guard result.count + word.count < 60 else { return result + "…" }
            result += " " + word
        }
        return result.count < words[0].count ? result + "…" : result
    }

    // "Screenshot.png, near the top left: The label is cut off"
    private static func line(_ note: FileNote, on name: String) -> String {
        func time(_ ms: Int) -> String {
            let fraction = ms % 1000 == 0 ? "" : String(format: ".%03d", ms % 1000)
            return "\(ms / 60_000):" + String(format: "%02d", ms / 1000 % 60) + fraction
        }
        var place = name
        if let start = note.startMS {
            place += note.endMS.map { ", \(time(start)) to \(time($0))" } ?? ", at \(time(start))"
        }
        if let x = note.x, let y = note.y {
            let row = ["top", "", "bottom"][min(2, Int(y * 3))], column = ["left", "", "right"][min(2, Int(x * 3))]
            let corner = [row, column].filter { !$0.isEmpty }.joined(separator: " ")
            place += corner.isEmpty ? ", near the middle" : ", near the \(corner)"
        }
        return "\(place): \(note.comment)"
    }

    /// The size in transit. Attachments grow by about a third in an email.
    var encodedBytes: Int { body.utf8.count + files.reduce(0) { $0 + $1.bytes.count } * 4 / 3 * 78 / 76 }

    /// The size in megabytes, if many mail services would refuse it.
    var oversized: Int? { encodedBytes > 20_000_000 ? encodedBytes / 1_000_000 : nil }

    /// A link carries the text but never the files.
    var link: URL? {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        let mailbox = to.split(separator: "@").map { Self.encode(String($0)) }.joined(separator: "@")
        return URL(string: "mailto:\(mailbox)?subject=\(Self.encode(subject))&body=\(Self.encode(lines))")
    }

    static func encode(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    /// Copy the files where a mail app can read them. Copies older than a day are removed.
    func writeFiles(in root: URL = .temporaryDirectory.appendingPathComponent("Email")) throws -> [URL] {
        let manager = FileManager.default
        let old = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in old {
            guard let date = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  date.timeIntervalSinceNow < -86_400 else { continue }
            try? manager.removeItem(at: folder)
        }
        guard !files.isEmpty else { return [] }
        let folder = root.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        return try files.map { file in
            let url = folder.appendingPathComponent(file.name)
            try file.bytes.write(to: url, options: .withoutOverwriting)
            return url
        }
    }
}
