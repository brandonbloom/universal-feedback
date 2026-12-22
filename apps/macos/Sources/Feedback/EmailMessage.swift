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

    init<Source: CommentFile>(to: String, manifest: Manifest, files sources: [Source], mention: Bool) {
        self.to = to
        let message = manifest.message ?? ""
        // Comments become sentences in the email. Attach a document we can’t read instead of losing it.
        let comments = try? sources.comments()
        let attached = sources.filter { comments == nil || $0.info.profile != "annotations" }
        var names = [UUID: String]()
        var used = Set<String>()
        files = attached.map { file in
            let name = Self.filename(file.info.name, avoiding: &used)
            names[file.id] = name
            return File(name: name, type: file.info.mediaType, bytes: file.bytes)
        }
        let document = MessageDocument(message, knows: { names[$0] != nil })
        var parts = [document.opening]
        for block in document.blocks { parts += ["[\(names[block.id]!)]", block.text] }
        let notes = attached.flatMap { file in
            (comments ?? []).filter { $0.artifactID == file.id }.map { Self.line($0, on: names[file.id]!) }
        }
        parts.append(notes.joined(separator: "\n"))
        if let app = manifest.app { parts.append("App: \(app)") }
        if mention { parts.append(Self.mention) }
        body = parts.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n\n")
        subject = manifest.subject ?? Self.firstWords(MessageDocument.words(message)) ?? "Feedback"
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

    // Mail apps save attachments by name, so two files can’t share one.
    private static func filename(_ name: String, avoiding used: inout Set<String>) -> String {
        let unsafe = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        var clean = name.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty || clean.hasPrefix(".") { clean = "Attachment" + clean }
        let path = clean as NSString
        let suffix = path.pathExtension.isEmpty ? "" : "." + path.pathExtension
        // The file system allows 255 bytes. Leave room for a number.
        var stem = path.deletingPathExtension
        while !stem.isEmpty, stem.utf8.count + suffix.utf8.count > 240 { stem.removeLast() }
        var result = stem + suffix
        var number = 2
        while !used.insert(result.lowercased()).inserted {
            result = "\(stem) \(number)\(suffix)"
            number += 1
        }
        return result
    }

    // "Screenshot.png, near the top left: The label is cut off"
    private static func line(_ note: MediaComment, on name: String) -> String {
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
    func warnings(for manifest: Manifest, parts: [UUID: Data]) throws -> [String] {
        var warnings = [String]()
        if encodedBytes > 20_000_000 {
            warnings.append("This email is about \(encodedBytes / 1_000_000) MB. Many mail services stop at 20 MB.")
        }
        // An address is expected in an email. A password or token isn’t.
        if try manifest.review(parts: parts).contains(where: { $0.flags.contains { $0 != "email" } }) {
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
