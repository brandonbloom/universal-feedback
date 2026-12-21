import Foundation
import UFB

enum Issue: String, LocalizedError {
    case file = "Choose up to 16 nonempty files totaling at most 16 MiB, with names up to 128 characters."
    case endpoint = "Enter an HTTPS origin or use HTTP on localhost or 127.0.0.1. Leave out credentials, paths and queries."
    case content = "Include a file or a message. Messages can contain up to 16,384 Unicode scalars."
    case incomplete = "The receiver has not confirmed all files. Retry to check again."
    var errorDescription: String? { rawValue }
}

struct Attachment: Codable, Identifiable {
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

struct Report: Codable, Identifiable {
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
            if subject?.generated == true { subject = nil }
            edited()
        }
    }
    var destination = ""
    var files: [Attachment] = [] { didSet { edited() } }
    var frozen: Manifest?
    var receipt: Receipt?
    var delivered = false
    var modified = Date()

    var title: String {
        if let value = frozen?.title ?? subject?.value { return value }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? files.first?.info.name ?? "Untitled" : text
    }

    var missingAttachment: MissingAttachment? {
        guard frozen == nil else { return nil }
        return MissingAttachment.check(message: message, mediaTypes: files.map { $0.info.mediaType })
    }

    var remaining: Int { (16 << 20) - files.reduce(0) { $0 + $1.bytes.count } }

    mutating func attach(_ bytes: Data, name: String, type: String) throws {
        guard frozen == nil, files.count < 16, !bytes.isEmpty, bytes.count <= remaining,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= 128 else { throw Issue.file }
        files.append(Attachment(info: Artifact(name: name, mediaType: type, data: bytes), bytes: bytes))
    }

    func origin() throws -> URL {
        guard let parts = URLComponents(string: destination), let host = parts.host, !host.isEmpty,
              parts.scheme == "https" || (parts.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              ["", "/"].contains(parts.path), (1...65535).contains(parts.port ?? 443),
              let url = parts.url else { throw Issue.endpoint }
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
              let value = try? Manifest(id: submissionID ?? id, message: message, title: subject?.value,
                                        titleSource: subject?.source, reportingApp: producer?.name,
                                        reportingAppVersion: producer?.version, artifacts: files.map(\.info))
        else { throw Issue.content }
        return value
    }

    @MainActor func send(transport: any Transport = DirectTransport(),
              checkpoint: (Report) throws -> Void,
              progress: @escaping @Sendable (String, Int) -> Void) async throws {
        let client = Client(base: try origin(), transport: transport)
        var copy = self
        let manifest = try declaration()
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
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw FeedbackError.response(status) }
        return data
    }
}
