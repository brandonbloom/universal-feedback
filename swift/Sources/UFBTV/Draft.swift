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
    private var built: Report?

    init(fields: KeyValuePairs<String, String> = [:], screenshot: Data? = nil, includesScreenshot: Bool = false) {
        self.fields = fields.map { ($0.key, $0.value) }
        self.screenshot = screenshot
        self.includesScreenshot = includesScreenshot && screenshot != nil
    }

    var isReady: Bool {
        includesScreenshot || !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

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
