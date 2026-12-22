import Foundation
import UFB

/// Feedback as an ordinary email. The person who gets it needs no account, app or special file.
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
    let to, subject, body: String
    let files: [File]

    /// - Parameter fields: The report’s fields. The tool that made it stays out of the email.
    init(to: String, draft: some MessageDraft, fields: [String: String], mention: Bool) {
        self.to = to
        // Mail apps save attachments by name, so two files can’t share one.
        let names = draft.paths.mapValues { String($0.dropFirst("attachments/".count)) }
        files = draft.files.map { File(name: names[$0.id]!, type: $0.info.mediaType, bytes: $0.bytes) }
        let document = draft.document
        var parts = [document.opening]
        for block in document.blocks { parts += ["[\(names[block.id]!)]", block.text] }
        let notes = draft.files.flatMap { file in
            draft.notes.filter { $0.file == file.id }.map { Self.line($0, on: names[file.id]!) }
        }
        parts.append(notes.joined(separator: "\n"))
        let details = [("App", fields["app"]), ("Version", fields["version"]), ("Security", fields["security"])]
        parts.append(details.compactMap { label, value in value.map { "\(label): \($0)" } }.joined(separator: "\n"))
        if mention { parts.append(Self.mention) }
        body = parts.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n\n")
        subject = fields["subject"] ?? Self.firstWords(MessageDocument.words(draft.message)) ?? "Feedback"
    }

    /// One ASCII mailbox with no display name or header syntax, matching web/mail.js.
    static func address(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("mailto:") { text.removeFirst(7) }
        let pattern = #"\A(?=.{1,64}@)[A-Za-z0-9_+-]+(\.[A-Za-z0-9_+-]+)*@([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\z"#
        guard text.utf8.count <= 254, text.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return text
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

    /// What the mail app’s own preview won’t point out.
    func warnings(for report: UFB.Report) -> [String] {
        var warnings = [String]()
        if encodedBytes > 20_000_000 {
            warnings.append("This email is about \(encodedBytes / 1_000_000) MB. Many mail services stop at 20 MB.")
        }
        // An address is expected in an email. A password or token isn’t.
        if report.screened().findings.values.contains(where: { $0.contains { $0 != "email" } }) {
            warnings.append("Your feedback may contain a password or other credential. Check it before sharing.")
        }
        return warnings
    }

    /// A link carries the text but never the files.
    var link: URL? {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: plain) ?? "" }
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        let mailbox = to.split(separator: "@").map { encode(String($0)) }.joined(separator: "@")
        return URL(string: "mailto:\(mailbox)?subject=\(encode(subject))&body=\(encode(lines))")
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
