import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A local validation failure, HTTP error or inconsistent receiver response.
public enum FeedbackError: Error { case invalid, response(Int), integrity }
/// The expected bytes and display metadata for one attachment.
public struct Artifact: Codable, Sendable {
    public let id: UUID
    public let name, mediaType, sha256, profile: String
    public let size: Int
    public let source: String?

    /// Declare an attachment using its byte count and lowercase SHA-256 digest.
    public init(id: UUID = UUID(), name: String, mediaType: String, size: Int,
                sha256: String, profile: String = "file", source: String? = nil) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.size = size
        self.sha256 = sha256
        self.profile = profile
        self.source = source
    }

    #if canImport(CryptoKit)
    /// Compute the SHA-256 digest from local bytes with CryptoKit.
    public init(name: String, mediaType: String, data: Data) {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        self.init(name: name, mediaType: mediaType, size: data.count, sha256: hash)
    }
    #endif
}

/// A declaration that can be submitted before its evidence arrives.
public struct Manifest: Codable, Sendable {
    public let id: UUID
    public let ufb: String
    public let message, app, component, traceId: String?
    public let artifacts: [Artifact]

    /// Create a draft with text, evidence or both. Keep the ID stable while retrying.
    public init(id: UUID = UUID(), message: String? = nil, app: String? = nil,
                component: String? = nil, traceId: String? = nil, artifacts: [Artifact] = []) throws {
        let text = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(text ?? "").isEmpty || !artifacts.isEmpty else { throw FeedbackError.invalid }
        self.ufb = Wire.version
        self.id = id
        self.message = text == "" ? nil : text
        self.app = app
        self.component = component
        self.traceId = traceId
        self.artifacts = artifacts
    }
}

/// Receiver limits and optional operations advertised before submission.
public struct Capabilities: Codable, Sendable {
    public let ufb: String
    public let maxBytes: Int
    public let chunkBytes: Int
    public let features: [String]
}

/// Proof of manifest acceptance. Transfers may still be incomplete.
public struct Receipt: Codable, Sendable {
    public let id: UUID
    public let received: String
}
/// The next byte offset the receiver expects for one artifact.
public struct Transfer: Codable, Sendable {
    public let id: UUID
    public let offset: Int
    public let complete: Bool
}
/// A follow-up message. Reuse its ID when retrying.
public struct Note: Codable, Sendable {
    public let id: UUID
    public let message: String
    /// Create a follow-up with an independent retry key.
    public init(id: UUID = UUID(), message: String) {
        self.id = id
        self.message = message
    }
}
/// A receiver snapshot including transfers and follow-up notes.
public struct Submission: Codable, Sendable {
    public let id: UUID
    public let received: String
    public let manifest: Manifest
    public let transfers: [Transfer]
    public let notes: [Note]
}

/// A request executor that throws on non-success status codes.
public protocol Transport: Sendable {
    /// Execute one request and return the successful response body.
    func perform(_ request: URLRequest) async throws -> Data
}
/// Executes UFB requests using the shared URL session.
public struct HTTPTransport: Transport {
    public init() {}
    /// Return response data for a successful HTTP request.
    public func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw FeedbackError.response(status) }
        return data
    }
}
/// The operations required to submit a declaration and read its state.
public protocol Receiver: Sendable {
    /// Submit a reviewed manifest.
    func submit(_ manifest: Manifest) async throws -> Receipt
    /// Read the latest receiver snapshot.
    func read(_ id: UUID) async throws -> Submission
}
/// Sends declarations and resumes transfers against one receiver origin.
public struct Client: Receiver {
    private let base: URL
    private let transport: any Transport
    /// Create a client with an optional custom transport.
    public init(base: URL, transport: any Transport = HTTPTransport()) {
        self.base = base
        self.transport = transport
    }
    private func call<T: Decodable>(_ path: String, _ method: String = "GET", id: UUID? = nil,
        part: UUID? = nil, offset: Int? = nil, body: Data? = nil) async throws -> T {
        var route = path.replacingOccurrences(of: "{id}", with: id?.uuidString ?? "")
            .replacingOccurrences(of: "{part}", with: part?.uuidString ?? "")
        if let offset { route += "?offset=\(offset)" }
        guard let url = URL(string: route, relativeTo: base)?.absoluteURL else { throw FeedbackError.invalid }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        if body != nil {
            req.setValue(part == nil ? "application/json" : "application/octet-stream",
                         forHTTPHeaderField: "Content-Type")
        }
        return try JSONDecoder().decode(T.self, from: await transport.perform(req))
    }
    /// Discover receiver limits and optional operations without sending a report.
    public func capabilities() async throws -> Capabilities {
        try await call(Wire.capabilities)
    }

    /// Submit a reviewed declaration. Retrying the same value recovers its receipt.
    public func submit(_ manifest: Manifest) async throws -> Receipt {
        let r: Receipt = try await call(Wire.submit, "POST", body: JSONEncoder().encode(manifest))
        guard r.id == manifest.id else { throw FeedbackError.integrity }
        return r
    }
    /// Fetch a snapshot of a submission, including current transfer offsets.
    public func read(_ id: UUID) async throws -> Submission { try await call(Wire.read, id: id) }
    /// List the most recent submissions visible to this receiver.
    public func history() async throws -> [Submission] { try await call(Wire.history) }
    /// Append a follow-up without modifying the original declaration.
    public func append(_ note: Note, to id: UUID) async throws -> Note {
        try await call(Wire.addNote, "POST", id: id, body: JSONEncoder().encode(note))
    }
    /// Resume a declared artifact. The progress callback receives acknowledged byte counts.
    public func upload(_ data: Data, artifact: Artifact, to id: UUID,
                       progress: @Sendable (Int) -> Void = { _ in }) async throws {
        let current = try await read(id)
        guard let state = current.transfers.first(where: { $0.id == artifact.id }),
              data.count == artifact.size, (0...data.count).contains(state.offset)
        else { throw FeedbackError.invalid }
        var start = state.offset
        while start < data.count {
            let end = min(data.count, start + Wire.chunkBytes)
            let result: Transfer = try await call(Wire.upload, "PUT", id: id, part: artifact.id,
                offset: start, body: data.subdata(in: (data.startIndex + start)..<(data.startIndex + end)))
            guard result.offset == end, result.id == artifact.id else { throw FeedbackError.integrity }
            start = end
            progress(start)
        }
    }
}
