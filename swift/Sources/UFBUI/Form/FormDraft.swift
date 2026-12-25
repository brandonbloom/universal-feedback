import Foundation
import UFB

/// Something about the draft that the person can fix.
struct FormProblem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// What someone has written in an app’s own form.
struct FormDraft: ComposedDraft, Codable {
    /// Something the app says about itself, such as its version.
    struct Detail: Codable, Equatable {
        let name, value: String
    }

    /// The report’s ID. It stays the same until something changes, so that a retry can’t count twice.
    private(set) var id = UUID()
    /// Whether this may have arrived already.
    private(set) var tried = false
    var message = "" {
        didSet {
            guard message != oldValue else { return }
            if subject?.generated == true, MessageDocument.words(message) != MessageDocument.words(oldValue) { subject = nil }
            followRemovals(from: oldValue)
            edited()
        }
    }
    // Fields write the same value again when they lose focus, which isn’t an edit.
    var subject: FeedbackTitle? { didSet { if subject?.value != oldValue?.value { edited() } } }
    var from: String? { didSet { if from != oldValue { edited() } } }
    var files: [Attachment] = [] { didSet { if files.map(\.id) != oldValue.map(\.id) { edited() } } }
    var notes: [FileNote] = [] { didSet { if notes != oldValue { edited() } } }
    var keepsLocation: [UUID: Bool]? { didSet { if keepsLocation != oldValue { edited() } } }
    var secrecy: Secrecy?
    let details: [Detail]
    var includesDetails = true { didSet { if includesDetails != oldValue { edited() } } }

    init(details: KeyValuePairs<String, String> = [:]) {
        self.details = details.map { Detail(name: $0.key, value: $0.value) }
    }

    /// Sending never freezes this form. A changed report is another one.
    var isSettled: Bool { false }

    private mutating func edited() {
        guard tried else { return }
        id = UUID()
        tried = false
    }

    mutating func willSend() { tried = true }

    /// The report as it leaves this device. The draft keeps its originals.
    @MainActor func outgoing() async throws -> Report {
        guard message.unicodeScalars.count <= 16384 else { throw FormProblem("Use up to 16,384 characters.") }
        let located = located(.never)
        guard !located.isEmpty else { return try written() }
        // Photos can be large.
        return try await Task.detached { [self] in
            var copy = self
            try copy.removeLocations(from: located)
            return try copy.written()
        }.value
    }

    /// The person’s own lines win over the app’s.
    private func written() throws -> Report {
        var fields = includesDetails ? Dictionary(details.map { ($0.name, $0.value) }) { $1 } : [:]
        fields["subject"] = subject?.value ?? fields["subject"]
        fields["from"] = from ?? fields["from"]
        return try written(id: id, fields: fields)
    }
}

/// Keeps the draft in the app’s own storage, as the person writes.
final class FormStore: @unchecked Sendable {
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60
    /// One for the whole app, because an app has one form.
    static let app = FormStore(URL.applicationSupportDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
        .appending(path: "Feedback Draft.plist"))

    private let file: URL
    // Everything goes through here in order, so an older draft never replaces a newer one.
    private let queue = DispatchQueue(label: "org.ufb.form", qos: .userInitiated)

    init(_ file: URL) { self.file = file }

    func load(now: Date = Date()) -> FormDraft? {
        queue.sync {
            guard let saved = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            guard now.timeIntervalSince(saved) < Self.lifetime, let data = try? Data(contentsOf: file),
                  let draft = try? PropertyListDecoder().decode(FormDraft.self, from: data) else {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            return draft
        }
    }

    func save(_ draft: FormDraft) async throws {
        try await run { file in
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(draft).write(to: file, options: .atomic)
        }
    }

    func delete() async throws {
        try await run { file in
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }

    private func run(_ work: @escaping (URL) throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [file] in done.resume(with: Result { try work(file) }) }
        }
    }
}
