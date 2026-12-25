import Foundation
import UFB

/// What the person has so far. It outlives the screen, so closing feedback never loses words.
struct Draft {
    static let path = Report.attachmentPaths(["Screenshot.jpg"])[0]

    let fields: [(name: String, value: String)]
    let screenshot: Data?
    var message = "" {
        didSet { if message != oldValue { built = nil } }
    }
    private(set) var includesScreenshot: Bool
    private let startedIncluded: Bool
    private var built: Report?

    init(fields: KeyValuePairs<String, String> = [:], screenshot: Data? = nil, includesScreenshot: Bool = false) {
        self.fields = fields.map { ($0.key, $0.value) }
        self.screenshot = screenshot
        startedIncluded = includesScreenshot && screenshot != nil
        self.includesScreenshot = startedIncluded
    }

    /// What goes along, one per line, for anyone who wants to know.
    var details: String {
        fields.filter { !$0.value.isEmpty }
            .map { name, value in
                // Two letters are initials, as in OS.
                (name.count < 3 ? name.uppercased() : name.prefix(1).uppercased() + name.dropFirst()) + ": " + value
            }
            .joined(separator: "\n")
    }

    var hasWords: Bool { !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var isReady: Bool { includesScreenshot || hasWords }

    /// Whether closing keeps it. A picture that was there from the start is nobody's work until it's sent.
    var isWorthKeeping: Bool { hasWords || includesScreenshot && (!startedIncluded || built != nil) }

    mutating func include(_ include: Bool) {
        guard screenshot != nil, include != includesScreenshot else { return }
        includesScreenshot = include
        built = nil
    }

    /// The same report until something changes, so that a retry can't count twice.
    mutating func report() throws -> Report {
        if let built { return built }
        let report = try Report(
            message: message.trimmingCharacters(in: .whitespacesAndNewlines),
            fields: Dictionary(fields.map { ($0.name, $0.value) }) { $1 },
            files: includesScreenshot ? [Self.path: screenshot!] : [:])
        built = report
        return report
    }
}
