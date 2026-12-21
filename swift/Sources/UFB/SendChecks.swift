import Foundation

/// A declarative reminder evaluated against draft text and attachment types.
public struct SendCheck: Equatable, Sendable {
    public enum Evidence: String, Sendable { case message, file, image, video }
    public let id: String
    public let ifMissing: Evidence
    public let message: String
    public let whenContains: String?

    /// Reject invalid local rules using the same limits as destination rules.
    public init?(id: String, ifMissing: Evidence, message: String, whenContains: String? = nil) {
        func line(_ text: String, limit: Int) -> Bool {
            validText(text, limit: limit) && text.unicodeScalars.allSatisfy {
                $0.value >= 32 && $0.value != 127 && !CharacterSet.newlines.contains($0)
            }
        }
        let letters = UInt8(ascii: "a")...UInt8(ascii: "z")
        guard (1...48).contains(id.utf8.count), letters.contains(id.utf8.first!),
              id.utf8.allSatisfy({ letters.contains($0) || (48...57).contains($0) || $0 == 45 }),
              line(message, limit: 200), whenContains.map({ line($0, limit: 64) }) ?? true
        else { return nil }
        self.id = id
        self.ifMissing = ifMissing
        self.message = message
        self.whenContains = whenContains
    }

    static func unique(_ rules: [Self]) -> [Self] {
        guard rules.count <= 16 else { return [] }
        var seen = Set<String>()
        return rules.filter { seen.insert($0.id).inserted }
    }
}

/// Keep destination advice distinct from application advice even for overlapping IDs.
public struct SendFinding: Equatable, Sendable {
    public enum Source: Sendable { case local, destination }
    public let source: Source
    public let check: SendCheck
}

/// Evaluate reminders offline, including on incomplete drafts.
public func sendFindings(message: String?, mediaTypes: [String], local: [SendCheck] = [],
                         discovered: [SendCheck] = []) -> [SendFinding] {
    // Match literal UTF-8 bytes without Unicode normalization or locale-sensitive folding.
    func folded(_ value: String) -> Data {
        Data(value.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 })
    }
    let text = message ?? ""
    let bytes = folded(text)
    let types = mediaTypes.map { $0.lowercased() }
    func findings(_ rules: [SendCheck], source: SendFinding.Source) -> [SendFinding] {
        SendCheck.unique(rules).compactMap { rule in
            if let literal = rule.whenContains, bytes.range(of: folded(literal)) == nil { return nil }
            let missing: Bool
            switch rule.ifMissing {
            case .message: missing = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .file: missing = types.isEmpty
            case .image: missing = !types.contains { $0.hasPrefix("image/") }
            case .video: missing = !types.contains { $0.hasPrefix("video/") }
            }
            return missing ? SendFinding(source: source, check: rule) : nil
        }
    }
    return findings(local, source: .local) + findings(discovered, source: .destination)
}
