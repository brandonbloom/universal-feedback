import Foundation

/// Text that looks like a password or key. It misses some, and it is sometimes wrong.
@_spi(Apps) public enum Secrets {
    /// What takes the place of removed text. Whoever gets the report reads this.
    public static let mark = "[removed]"

    // The first group is the value alone, so the words around it stay.
    private static let labeled = [
        #"(?i)\b(?:bearer|basic)[ \t]+([\w.+/=~-]{6,})"#,
        #"(?i)\b(?:password|passwd|passcode|token|secret|api[_-]?key)\b["' \t]*[:=][ \t]*["']?([^\s,"'}]+)"#
    ].map { try! NSRegularExpression(pattern: $0) }
    private static let known = [
        #"\b((?:gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{10,})"#,
        #"\b(AKIA[0-9A-Z]{16})\b"#,
        #"\b(xox[abprs]-[a-zA-Z0-9-]{10,})"#,
        #"\b(eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]+)"#,
        #"://[^\s/:@]+:([^\s/@]{3,})@"#,
        #"(-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z))"#
    ].map { try! NSRegularExpression(pattern: $0) }

    public static func ranges(in text: String) -> [NSRange] {
        let source = text as NSString, all = NSRange(location: 0, length: source.length)
        var found = [NSRange]()
        func add(_ range: NSRange) {
            let value = source.substring(with: range)
            guard range.length > 0, !mark.contains(value), !value.hasPrefix(mark) else { return }
            if let index = found.firstIndex(where: { NSIntersectionRange($0, range).length > 0 }) {
                found[index] = NSUnionRange(found[index], range)
            } else { found.append(range) }
        }
        for rule in known { for match in rule.matches(in: text, range: all) { add(match.range(at: 1)) } }
        for rule in labeled {
            for match in rule.matches(in: text, range: all) {
                var range = match.range(at: 1)
                while range.length > 0, ".,;:!?)".contains(source.substring(with: NSRange(location: NSMaxRange(range) - 1, length: 1))) {
                    range.length -= 1
                }
                if isLikely(range, in: source) { add(range) }
            }
        }
        return found.sorted { $0.location < $1.location }
    }

    /// “Password: field is empty” is about a password. A lone word, or one with digits and signs, may be one.
    private static func isLikely(_ range: NSRange, in source: NSString) -> Bool {
        guard range.length >= 4 else { return false }
        if source.substring(with: range).contains(where: { !$0.isLetter }) { return true }
        let line = source.lineRange(for: range), end = NSMaxRange(range)
        let rest = source.substring(with: NSRange(location: end, length: NSMaxRange(line) - end))
        return !rest.contains(where: \.isLetter)
    }

    /// Each value once.
    public static func values(in texts: [String]) -> [String] {
        var seen = Set<String>()
        return texts.flatMap { text in ranges(in: text).map { (text as NSString).substring(with: $0) } }
            .filter { seen.insert($0).inserted }
    }

    public static func marks(in text: String) -> [NSRange] {
        let source = text as NSString
        var found = [NSRange](), start = 0
        while true {
            let range = source.range(of: mark, range: NSRange(location: start, length: source.length - start))
            guard range.location != NSNotFound else { return found }
            found.append(range)
            start = NSMaxRange(range)
        }
    }
}

/// What the marks in a message replaced, in order. It stays in memory, so closing the app forgets it.
@_spi(Apps) public struct Removals: Equatable {
    /// Nil where nobody knows what was there, such as after the app opens again.
    public private(set) var originals: [String?] = []

    public init() {}

    /// Keep each original with its mark while the text around it changes.
    public mutating func follow(_ old: String, _ new: String) {
        guard old != new else { return }
        let marks = Secrets.marks(in: new)
        guard !marks.isEmpty else { originals = []; return }
        let before = Array(old.utf16), after = Array(new.utf16)
        let count = Secrets.marks(in: old).count
        if originals.count != count { originals = Array(repeating: nil, count: count) }
        var start = 0
        while start < min(before.count, after.count), before[start] == after[start] { start += 1 }
        var end = 0
        while end < min(before.count, after.count) - start,
              before[before.count - 1 - end] == after[after.count - 1 - end] { end += 1 }
        let head = marks.filter { NSMaxRange($0) <= start }.count
        let tail = marks.filter { $0.location >= after.count - end && NSMaxRange($0) > start }.count
        let changed = originals.dropFirst(head).dropLast(tail), size = marks.count - head - tail
        // Marks inside a larger edit are the same ones if none came or went.
        let middle: [String?] = changed.count == size ? Array(changed) : Array(repeating: nil, count: size)
        originals = Array(originals.prefix(head)) + middle + Array(originals.suffix(tail))
    }

    public mutating func note(_ original: String, at index: Int) {
        if originals.indices.contains(index) { originals[index] = original }
    }
}

/// What the person decided about likely passwords and keys in a draft.
/// It is never written to disk, so a removed value is gone once the draft closes.
@_spi(Apps) public struct Secrecy: Codable {
    public var kept = Set<String>()
    public var removals = Removals()

    private enum Nothing: CodingKey {}

    public init() {}
    public init(from decoder: Decoder) {}
    public func encode(to encoder: Encoder) { _ = encoder.container(keyedBy: Nothing.self) }
}

@_spi(Apps) public extension MessageDraft {
    /// The place of a mark among all of the marks in the message.
    /// - Parameter id: The file above the text that has the mark.
    func index(ofMarkAt location: Int, after id: UUID?) -> Int {
        let document = document
        var before = 0
        if id != nil {
            before += Secrets.marks(in: document.opening).count
            for block in document.blocks.prefix(while: { $0.id != id }) { before += Secrets.marks(in: block.text).count }
        }
        return before + Secrets.marks(in: document.text(after: id)).filter { $0.location < location }.count
    }
}
