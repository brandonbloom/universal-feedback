import Foundation

/// What a quick local look for private details found. It misses things, so the person
/// still needs to check. An empty result doesn't mean that a report is safe to share.
public struct Screening: Sendable, Equatable {
    /// Kinds of private details by path. The matched text is never included.
    public let findings: [String: [String]]
    /// Paths of files that only a person can check, such as pictures.
    public let unchecked: [String]
}

extension Report {
    /// Look for private details in the message, the fields, the file names and text files up to 1 MiB.
    public func screened() -> Screening {
        var found = [Self.markdownName: privateDetails(([markdown] + files.keys.sorted()).joined(separator: "\n"))]
        var unchecked = [String]()
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            if data.count <= 1 << 20, !data.contains(0), let text = String(data: data, encoding: .utf8) {
                found[path] = privateDetails(text)
            } else {
                unchecked.append(path)
            }
        }
        return Screening(findings: found.filter { !$0.value.isEmpty }, unchecked: unchecked)
    }
}

func privateDetails(_ text: String) -> [String] {
    let rules = [
        ("authorization", #"(?i)\b(bearer|basic)\s+[\w.+/=-]{6,}"#),
        ("credential", #"(?i)\b(password|token|secret|api[_-]?key)\b["'\s]*[:=]\s*[^\s,}]+"#),
        ("email", #"[\w.+-]@[\w.-]+\.[a-zA-Z]{2,}"#),
        ("known-token", #"(gh[pousr]_|github_pat_|sk-)[a-zA-Z0-9_-]{10,}"#),
        ("private-key", #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#),
    ]
    return rules.compactMap { name, pattern in
        text.range(of: pattern, options: .regularExpression) == nil ? nil : name
    }
}
