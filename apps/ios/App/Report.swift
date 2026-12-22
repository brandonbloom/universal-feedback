import Foundation
import UFB

enum Issue: String, LocalizedError {
    case file = "Choose up to 16 nonempty files totaling at most 16 MiB, with names up to 128 characters."
    case endpoint = "Enter an HTTPS origin or use HTTP on localhost or 127.0.0.1. Leave out credentials, paths and queries."
    case content = "Include a file or a message. Messages can contain up to 16,384 Unicode scalars."
    case account = "Sign in with the Fulbloom account that started this delivery, or copy it to a new draft."
    case incomplete = "The receiver has not confirmed all files. Retry to check again."
    var errorDescription: String? { rawValue }
}

struct Attachment: Codable, CommentFile {
    let info: Artifact
    let bytes: Data
    var id: UUID { info.id }
}

struct ReportingApp: Codable {
    let name: String
    let version: String

    static var current: Self? {
        let bundle = Bundle.main
        guard let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return nil }
        return Self(name: name, version: version)
    }
}

struct Report: Codable, Identifiable, MessageDraft {
    var id = UUID()
    // Keep the library key stable when editing a previously exported draft.
    var submissionID: UUID?
    var exported: Bool?
    // Keep the original producer when drafts survive app updates.
    private(set) var producer: ReportingApp? = .current
    var subject: FeedbackTitle? { didSet { edited() } }
    var message = "" {
        didSet {
            guard message != oldValue else { return }
            if subject?.generated == true, MessageDocument.words(message) != MessageDocument.words(oldValue) {
                subject = nil
            }
            edited()
        }
    }
    var destination = ""
    var files: [Attachment] = [] { didSet { edited() } }
    // A local retry binding only. Never add it to the manifest or exported bundle.
    private(set) var householdReporter: String?
    private(set) var frozenOrigin: URL?
    var frozen: Manifest?
    var receipt: Receipt?
    var delivered = false
    var modified = Date()

    static func newDraft(useHousehold: Bool) -> Report {
        Report(destination: useHousehold ? Household.origin.absoluteString : "")
    }

    var title: String {
        if let value = frozen?.subject ?? subject?.value { return value }
        let text = MessageDocument.words(message).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? files.first?.info.name ?? "No subject" : text
    }

    var sendChecks: SendChecks? {
        guard frozen == nil else { return nil }
        return SendChecks(message: message, mediaTypes: files.map { $0.info.mediaType })
    }

    func sendWarning() throws -> String? {
        let url = try origin()
        guard frozen == nil else { return nil }
        var warnings = [String]()
        if let missing = sendChecks { warnings.append(missing.message) }
        if !Household.matches(url) {
            let manifest = try declaration()
            let checks = try manifest.review(parts: Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.bytes) }))
            if !files.isEmpty {
                warnings.append("This destination will receive \(files.count == 1 ? "the attached file" : "all \(files.count) attached files"), including filenames and metadata.")
            }
            if checks.contains(where: { !$0.flags.isEmpty }) {
                warnings.append("Your report may contain a private address or credential. Check it before sharing.")
            }
            if checks.contains(where: { $0.status != "screened" }) {
                warnings.append("Some file contents couldn’t be checked on this device.")
            }
        }
        guard !warnings.isEmpty else { return nil }
        return (["Send to \(url.absoluteString)?"] + warnings).joined(separator: "\n\n")
    }

    var remaining: Int { (16 << 20) - files.reduce(0) { $0 + $1.bytes.count } }

    mutating func attach(_ bytes: Data, name: String, type: String) throws {
        guard frozen == nil, files.count < 16, !bytes.isEmpty, bytes.count <= remaining,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= 128 else { throw Issue.file }
        files.append(Attachment(info: Artifact(name: name, mediaType: type, data: bytes), bytes: bytes))
    }

    // Removing a file takes its comments and its place in the message with it.
    mutating func remove(_ file: Attachment) throws {
        let kept = try files.removing(file, limit: 16 << 20)
        unplace(file.id)
        files = kept
    }

    func origin() throws -> URL {
        guard let parts = URLComponents(string: destination), let host = parts.host, !host.isEmpty,
              parts.scheme == "https" || (parts.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              ["", "/"].contains(parts.path), (1...65535).contains(parts.port ?? 443),
              let url = parts.url, frozenOrigin == nil || frozenOrigin == url else { throw Issue.endpoint }
        return url
    }

    private mutating func edited() {
        if exported == true && frozen == nil {
            submissionID = UUID()
            exported = false
        }
    }

    mutating func archive() throws -> Data {
        let manifest = try declaration()
        let bytes = try manifest.archive(parts: Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.bytes) }))
        exported = true
        return bytes
    }

    func declaration() throws -> Manifest {
        if let frozen { return frozen }
        guard message.unicodeScalars.count <= 16384,
              let value = try? Manifest(id: submissionID ?? id, message: message, subject: subject?.value,
                                        subjectSource: subject?.source, reportingApp: producer?.name,
                                        reportingAppVersion: producer?.version, artifacts: files.map(\.info))
        else { throw Issue.content }
        return value
    }

    @MainActor func send(transport: any Transport = DirectTransport(), reporter: String? = nil,
              checkpoint: (Report) throws -> Void,
              progress: @escaping @Sendable (String, Int) -> Void) async throws {
        let url = try origin()
        let client = Client(base: url, transport: transport)
        var copy = self
        if Household.matches(url) {
            guard let reporter, Household.validReporter(reporter),
                  frozen == nil || householdReporter == reporter else { throw Issue.account }
            copy.householdReporter = reporter
        } else if householdReporter != nil || reporter != nil {
            throw Issue.endpoint
        }
        let manifest = try declaration()
        copy.frozenOrigin = url
        copy.frozen = manifest
        try checkpoint(copy)
        if copy.receipt == nil {
            copy.receipt = try await client.submit(manifest)
            try checkpoint(copy)
        }
        for file in files {
            try await client.upload(file.bytes, artifact: file.info, to: manifest.id) { progress(file.info.name, $0) }
        }
        if !files.isEmpty {
            let snapshot = try await client.read(manifest.id)
            guard snapshot.id == manifest.id, files.allSatisfy({ file in
                snapshot.transfers.contains { $0.id == file.id && $0.complete && $0.offset == file.bytes.count }
            }) else { throw Issue.incomplete }
        }
        copy.delivered = true
        try checkpoint(copy)
    }
}

// A redirect must never move reviewed content to another origin.
final class DirectTransport: NSObject, Transport, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func perform(_ request: URLRequest) async throws -> Data {
        try await response(request).0
    }

    func response(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw FeedbackError.invalid }
        guard (200..<300).contains(http.statusCode) else { throw FeedbackError.response(http.statusCode) }
        return (data, http)
    }
}

// Compare only editable fields. Attachment bytes are immutable for a given ID.
struct DraftSnapshot: Equatable {
    private let message: String
    private let subject: String?
    private let generated: Bool
    private let destination: String
    private let files: [UUID]

    init(_ report: Report) {
        message = report.message
        subject = report.subject?.text
        generated = report.subject?.generated == true
        destination = report.destination
        files = report.files.map(\.id)
    }

    func risksLosingEdits(in report: Report) -> Bool {
        guard report.frozen == nil else { return false }
        if message != report.message || destination != report.destination || files != report.files.map(\.id) {
            return true
        }
        // An automatic suggestion on reopening a saved draft is not a user edit.
        if subject == nil && report.subject?.generated == true { return false }
        return (subject ?? "") != (report.subject?.text ?? "") || generated != (report.subject?.generated ?? false)
    }
}
