import Foundation

/// Text that looks like a password or key. It misses some, and it is sometimes wrong.
enum Secrets {
    /// What takes the place of removed text. Whoever gets the report reads this.
    static let mark = "[removed]"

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

    static func ranges(in text: String) -> [NSRange] {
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

    static func marks(in text: String) -> [NSRange] {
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
struct Removals: Equatable {
    /// Nil where nobody knows what was there, such as after the app opens again.
    private(set) var originals: [String?] = []

    /// Keep each original with its mark while the text around it changes.
    mutating func follow(_ old: String, _ new: String) {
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

    mutating func note(_ original: String, at index: Int) {
        if originals.indices.contains(index) { originals[index] = original }
    }
}

extension Draft {
    /// Each value once, from everything the person typed.
    var secrets: [String] {
        let document = document
        var texts = [title?.value ?? "", document.opening]
        texts += document.blocks.map(\.text)
        texts.append(from ?? "")
        texts += notes.map(\.comment)
        var seen = Set<String>()
        return texts.flatMap { text in Secrets.ranges(in: text).map { (text as NSString).substring(with: $0) } }
            .filter { seen.insert($0).inserted }
    }
}

extension Composer {
    private func index(ofMarkAt location: Int, after id: UUID?) -> Int {
        let document = draft.document
        var before = 0
        if id != nil {
            before += Secrets.marks(in: document.opening).count
            for block in document.blocks.prefix(while: { $0.id != id }) { before += Secrets.marks(in: block.text).count }
        }
        return before + Secrets.marks(in: document.text(after: id)).filter { $0.location < location }.count
    }

    /// What a mark in the message replaced, if this Mac still knows.
    func original(at location: Int, after id: UUID?) -> String? {
        let index = index(ofMarkAt: location, after: id)
        return removals.originals.indices.contains(index) ? removals.originals[index] : nil
    }

    /// Call this once the mark is in the message.
    func noteRemoval(of value: String, at location: Int, after id: UUID?) {
        removals.note(value, at: index(ofMarkAt: location, after: id))
    }

    /// Takes a value out of everything the person typed.
    func removeSecret(_ value: String) {
        guard !value.isEmpty, !Secrets.mark.contains(value) else { return }
        let places: [UUID?] = [nil] + draft.document.blocks.map(\.id)
        for id in places {
            while true {
                let text = draft.document.text(after: id) as NSString
                let range = text.range(of: value)
                guard range.location != NSNotFound else { break }
                draft.setText(text.replacingCharacters(in: range, with: Secrets.mark), after: id)
                noteRemoval(of: value, at: range.location, after: id)
            }
        }
        if let title = draft.title, title.text.contains(value) {
            draft.title = FeedbackTitle(text: title.text.replacingOccurrences(of: value, with: Secrets.mark))
        }
        if let from = draft.from, from.contains(value) {
            draft.from = from.replacingOccurrences(of: value, with: Secrets.mark)
        }
        if draft.notes.contains(where: { $0.comment.contains(value) }) {
            draft.notes = draft.notes.map { note in
                FileNote(id: note.id, file: note.file, comment: note.comment.replacingOccurrences(of: value, with: Secrets.mark),
                         x: note.x, y: note.y, startMS: note.startMS, endMS: note.endMS)
            }
        }
    }
}
