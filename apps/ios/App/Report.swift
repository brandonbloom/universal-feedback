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

struct Report: Codable, Identifiable {
    var id = UUID()
    var message = ""
    var destination = ""
    var files: [Attachment] = []
    var frozen: Manifest?
    var receipt: Receipt?
    var delivered = false
    var modified = Date()

    var title: String {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? files.first?.info.name ?? "Untitled" : text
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

    func declaration() throws -> Manifest {
        if let frozen { return frozen }
        guard message.unicodeScalars.count <= 16384,
              let value = try? Manifest(id: id, message: message, artifacts: files.map(\.info))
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
            try await client.upload(file.bytes, artifact: file.info, to: id) { progress(file.info.name, $0) }
        }
        if !files.isEmpty {
            let snapshot = try await client.read(id)
            guard snapshot.id == id, files.allSatisfy({ file in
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
