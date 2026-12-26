import Foundation
import UFB

/// A caret in the message. `after` is the picture above the text, or nil for the opening text.
@_spi(Apps) public struct MessagePosition: Equatable {
    public var after: UUID?
    public var offset: Int // UTF-16 units

    public init(after: UUID? = nil, offset: Int = 0) {
        self.after = after
        self.offset = offset
    }
}

/// Where the next picture goes. Focus stays set until a text view takes it.
@_spi(Apps) @MainActor public final class MessageCursor {
    public var position: MessagePosition?
    public var focus: MessagePosition?

    public init(focus: MessagePosition? = nil) { self.focus = focus }
}

/// The message as text with pictures between paragraphs.
///
/// The message string is the only record of the order. A placed picture is a Markdown image alone in its
/// own paragraph, and a video is a link. Drafts name the file by its ID, so renaming or adding another
/// never breaks it. Reports name its path, as spec/sink.md describes. Reading and writing keep typed text exact.
@_spi(Apps) public struct MessageDocument: Equatable {
    public struct Block: Equatable, Identifiable {
        public let id: UUID
        public var label: String
        public var picture = true
        public var text = ""
    }

    public var opening = ""
    public private(set) var blocks: [Block] = []

    private static let reference = try! NSRegularExpression(
        pattern: #"^!?\[((?:\\.|[^\\\[\]])*)\]\(<?artifacts/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})>?\)\r?$"#)

    public init(_ message: String, knows: (UUID) -> Bool = { _ in true }) {
        let lines = message.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
        func blank(_ index: Int) -> Bool {
            !lines.indices.contains(index) || lines[index].allSatisfy(\.isWhitespace)
        }
        var text = [String]()
        var fence: (mark: Character, count: Int)?
        // Each placed file has an empty line on either side. Two in a row share one.
        func finish(beforeFile: Bool) {
            if !blocks.isEmpty, !text.isEmpty { text.removeFirst() }
            if beforeFile, !text.isEmpty { text.removeLast() }
            let value = text.joined(separator: "\n")
            if blocks.isEmpty { opening = value } else { blocks[blocks.count - 1].text = value }
            text = []
        }
        for (index, line) in lines.enumerated() {
            let trimmed = line.drop { $0 == " " }
            if line.count - trimmed.count <= 3, let mark = trimmed.first, mark == "`" || mark == "~" {
                let count = trimmed.prefix { $0 == mark }.count
                if let open = fence {
                    if mark == open.mark, count >= open.count, trimmed.dropFirst(count).allSatisfy(\.isWhitespace) {
                        fence = nil
                    }
                } else if count >= 3 { fence = (mark, count) }
            } else if fence == nil, blank(index - 1), blank(index + 1), let file = Self.file(in: line),
                      knows(file.id), !blocks.contains(where: { $0.id == file.id }) {
                finish(beforeFile: true)
                blocks.append(file)
                continue
            }
            text.append(line)
        }
        finish(beforeFile: false)
    }

    private static func file(in line: String) -> Block? {
        guard line.hasPrefix("!") || line.hasPrefix("[") else { return nil }
        let source = line as NSString
        guard let match = reference.firstMatch(in: line, range: NSRange(location: 0, length: source.length)),
              let id = UUID(uuidString: source.substring(with: match.range(at: 2))) else { return nil }
        let label = source.substring(with: match.range(at: 1))
            .replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression)
        return Block(id: id, label: label, picture: line.hasPrefix("!"))
    }

    public var message: String {
        write { block in
            let label = block.label.replacingOccurrences(of: #"[\\\[\]]"#, with: #"\\$0"#, options: .regularExpression)
            return "\(block.picture ? "!" : "")[\(label)](artifacts/\(block.id.uuidString.lowercased()))"
        }
    }

    /// The message for a report, where each placed file has a path.
    public func written(paths: [UUID: String]) -> String {
        write { UFB.Report.place(paths[$0.id]!, label: $0.label) }
    }

    private func write(_ place: (Block) -> String) -> String {
        var parts = opening.isEmpty ? [] : [opening]
        for block in blocks {
            parts.append(place(block))
            if !block.text.isEmpty { parts.append(block.text) }
        }
        return parts.joined(separator: "\n\n")
    }

    /// The written words, for titles and reminders. Filenames are not something the person said.
    public static func words(_ message: String) -> String {
        let document = Self(message)
        return ([document.opening] + document.blocks.map(\.text)).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// A plain-text rendering for lists and views without the files.
    public static func summary(_ message: String) -> String {
        let document = Self(message)
        let rest = document.blocks.flatMap { ["[\($0.label.isEmpty ? "File" : $0.label)]", $0.text] }
        return ([document.opening] + rest).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    public func contains(_ id: UUID) -> Bool { blocks.contains { $0.id == id } }

    public func text(after id: UUID?) -> String {
        guard let id else { return opening }
        return blocks.first { $0.id == id }?.text ?? ""
    }

    public mutating func setText(_ text: String, after id: UUID?) {
        guard let id else { opening = text; return }
        guard let index = blocks.firstIndex(where: { $0.id == id }) else { return }
        blocks[index].text = text
    }

    // Inside a code block a reference is ordinary text, so the file would lose its place.
    private var keepsPlaces: Bool { Self(message, knows: contains).blocks.map(\.id) == blocks.map(\.id) }

    /// Split the text at the caret. Returns false if a file can't go there.
    public mutating func place(_ id: UUID, label: String, picture: Bool = true, at position: MessagePosition?) -> Bool {
        guard !contains(id) else { return false }
        var copy = self
        let target = position.flatMap { $0.after == nil || contains($0.after!) ? $0 : nil }
            ?? MessagePosition(after: blocks.last?.id, offset: .max)
        let text = copy.text(after: target.after) as NSString
        let offset = min(max(0, target.offset), text.length)
        let split = offset < text.length ? text.rangeOfComposedCharacterSequence(at: offset).location : offset
        let before = text.substring(to: split).replacingOccurrences(of: #"\s+\z"#, with: "", options: .regularExpression)
        let after = text.substring(from: split).replacingOccurrences(of: #"\A\s+"#, with: "", options: .regularExpression)
        copy.setText(before, after: target.after)
        let label = label.split(whereSeparator: \.isNewline).joined(separator: " ")
        let index = target.after.flatMap { after in blocks.firstIndex { $0.id == after } }.map { $0 + 1 } ?? 0
        copy.blocks.insert(Block(id: id, label: label, picture: picture, text: after), at: index)
        guard copy.keepsPlaces else { return false }
        self = copy
        return true
    }

    /// Take a file out and join the text around it.
    public mutating func remove(_ id: UUID) {
        guard let index = blocks.firstIndex(where: { $0.id == id }) else { return }
        let text = blocks.remove(at: index).text
        let previous = index > 0 ? blocks[index - 1].id : nil
        setText([self.text(after: previous), text].filter { !$0.isEmpty }.joined(separator: "\n\n"), after: previous)
    }

    /// Move a file past the neighboring paragraph or file. Returns nil at either end.
    public func moving(_ id: UUID, up: Bool) -> Self? {
        enum Item { case text(String), file(Block) }
        func paragraphs(_ text: String) -> [Item] {
            text.components(separatedBy: "\n\n").filter { !$0.allSatisfy(\.isWhitespace) }.map { .text($0) }
        }
        var items = paragraphs(opening)
        for block in blocks { items += [.file(block)] + paragraphs(block.text) }
        guard var index = items.firstIndex(where: { if case .file(let file) = $0 { file.id == id } else { false } })
        else { return nil }
        while items.indices.contains(index + (up ? -1 : 1)) {
            let next = index + (up ? -1 : 1)
            items.swapAt(index, next)
            index = next
            var result = Self("")
            for item in items {
                switch item {
                case .file(let file): result.blocks.append(Block(id: file.id, label: file.label, picture: file.picture))
                case .text(let text):
                    let last = result.blocks.last?.id
                    let existing = result.text(after: last)
                    result.setText(existing.isEmpty ? text : existing + "\n\n" + text, after: last)
                }
            }
            if result.keepsPlaces { return result }
        }
        return nil
    }
}

@_spi(Apps) public extension MessageDraft {
    var document: MessageDocument {
        let known = Set(files.map(\.id))
        return MessageDocument(message, knows: known.contains)
    }

    mutating func setText(_ text: String, after id: UUID?) {
        var document = document
        document.setText(text, after: id)
        message = document.message
    }

    /// Returns the caret below the placed file, or nil if it stayed outside the message.
    @discardableResult
    mutating func place(_ file: File, at position: MessagePosition?) -> MessagePosition? {
        var document = document
        guard file.isMedia, files.contains(where: { $0.id == file.id }),
              document.place(file.id, label: file.info.name,
                             picture: file.info.mediaType.hasPrefix("image/"), at: position) else { return nil }
        message = document.message
        return MessagePosition(after: file.id)
    }

    /// Takes a file out of the message and returns the position where the text around it joins.
    @discardableResult
    mutating func unplace(_ id: UUID) -> MessagePosition? {
        var document = document
        guard let index = document.blocks.firstIndex(where: { $0.id == id }) else { return nil }
        let previous = index > 0 ? document.blocks[index - 1].id : nil
        let offset = (document.text(after: previous) as NSString).length
        document.remove(id)
        message = document.message
        return MessagePosition(after: previous, offset: offset)
    }
    /// Removing a file takes its comments and its place in the message with it.
    mutating func forget(_ file: UUID) {
        unplace(file)
        if notes.contains(where: { $0.file == file }) { notes.removeAll { $0.file == file } }
    }
}
