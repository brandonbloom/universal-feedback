import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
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

    /// Compute the SHA-256 digest from local bytes.
    public init(name: String, mediaType: String, data: Data) {
        self.init(name: name, mediaType: mediaType, data: data, profile: "file")
    }

    /// Hash selected bytes and include an explicit evidence profile or source.
    public init(name: String, mediaType: String, data: Data, profile: String = "file", source: String? = nil) {
        self.init(name: name, mediaType: mediaType, size: data.count, sha256: Self.digest(data),
                  profile: profile, source: source)
    }
}

/// A declaration that can be submitted before its evidence arrives.
public struct Manifest: Codable, Sendable {
    public let id: UUID
    /// The protocol revision used to compare receiver capabilities.
    public var ufb: String { Wire.version }
    /// Exact schema identifier written to feedback.yaml and JSON declarations.
    public let schema: String
    static let schemaID = "https://brandonbloom.github.io/universal-feedback/spec/\(Wire.version)/manifest.schema.json"
    public let message, app, component, traceId: String?
    /// Name and version of the reporting client. Supply both or omit both.
    public let reportingApp, reportingAppVersion: String?
    /// An optional single-line summary of the feedback.
    public let subject: String?
    /// Use "generated" for an unedited machine suggestion. Omit after editing.
    public let subjectSource: String?
    public let artifacts: [Artifact]

    /// Create a draft with text, evidence or both. Keep the ID stable while retrying.
    public init(id: UUID = UUID(), message: String? = nil,
                subject: String? = nil, subjectSource: String? = nil, app: String? = nil,
                reportingApp: String? = nil, reportingAppVersion: String? = nil,
                component: String? = nil, traceId: String? = nil, artifacts: [Artifact] = []) throws {
        let text = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(text ?? "").isEmpty || !artifacts.isEmpty else { throw FeedbackError.invalid }
        self.schema = Self.schemaID
        self.id = id
        self.message = text == "" ? nil : text
        self.subject = subject
        self.subjectSource = subjectSource
        self.app = app
        self.reportingApp = reportingApp
        self.reportingAppVersion = reportingAppVersion
        self.component = component
        self.traceId = traceId
        self.artifacts = artifacts
        try validate()
    }
}

// Apply wire defaults only to omitted keys. Explicit null is invalid for both.
extension Artifact {
    /// Decode a declaration, defaulting an omitted profile to file.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        mediaType = try fields.decode(String.self, forKey: .mediaType)
        size = try fields.decode(Int.self, forKey: .size)
        sha256 = try fields.decode(String.self, forKey: .sha256)
        profile = fields.contains(.profile) ? try fields.decode(String.self, forKey: .profile) : "file"
        source = try fields.decodeIfPresent(String.self, forKey: .source)
        try validateMetadata()
    }
}

extension Manifest {
    private enum CodingKeys: String, CodingKey {
        case schema = "$schema"
        case id, message, app, component, traceId, reportingApp, reportingAppVersion, subject, subjectSource, artifacts
    }
    private enum LegacyKeys: String, CodingKey { case ufb, title, titleSource }

    /// Decode a declaration, preserving message whitespace and defaulting missing evidence to an empty list.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if legacy.contains(.ufb) {
            guard !fields.contains(.schema), try legacy.decode(String.self, forKey: .ufb) == Wire.version else {
                throw FeedbackError.invalid
            }
            schema = Self.schemaID
        } else {
            schema = try fields.decode(String.self, forKey: .schema)
        }
        message = try fields.decodeIfPresent(String.self, forKey: .message)
        if legacy.contains(.title) || legacy.contains(.titleSource) {
            guard !fields.contains(.subject), !fields.contains(.subjectSource) else { throw FeedbackError.invalid }
            subject = try legacy.decodeIfPresent(String.self, forKey: .title)
            subjectSource = try legacy.decodeIfPresent(String.self, forKey: .titleSource)
        } else {
            subject = try fields.decodeIfPresent(String.self, forKey: .subject)
            subjectSource = try fields.decodeIfPresent(String.self, forKey: .subjectSource)
        }
        app = try fields.decodeIfPresent(String.self, forKey: .app)
        reportingApp = try fields.decodeIfPresent(String.self, forKey: .reportingApp)
        reportingAppVersion = try fields.decodeIfPresent(String.self, forKey: .reportingAppVersion)
        component = try fields.decodeIfPresent(String.self, forKey: .component)
        traceId = try fields.decodeIfPresent(String.self, forKey: .traceId)
        artifacts = fields.contains(.artifacts) ? try fields.decode([Artifact].self, forKey: .artifacts) : []
        try validate()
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
    private func request(_ path: String, _ method: String = "GET", id: UUID? = nil,
        part: UUID? = nil, offset: Int? = nil, body: Data? = nil) async throws -> Data {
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
        return try await transport.perform(req)
    }

    private func call<T: Decodable>(_ path: String, _ method: String = "GET", id: UUID? = nil,
        part: UUID? = nil, offset: Int? = nil, body: Data? = nil) async throws -> T {
        let data = try await request(path, method, id: id, part: part, offset: offset, body: body)
        return try JSONDecoder().decode(T.self, from: data)
    }
    /// Discover receiver limits and optional operations without sending a report.
    public func capabilities() async throws -> Capabilities {
        try await call(Wire.capabilities)
    }

    /// Submit a reviewed declaration. Retrying the same value recovers its receipt.
    public func submit(_ manifest: Manifest) async throws -> Receipt {
        let r: Receipt = try await call(Wire.submit, "POST", body: manifest.validatedJSON())
        guard r.id == manifest.id else { throw FeedbackError.integrity }
        return r
    }
    /// Fetch a snapshot of a submission, including current transfer offsets.
    public func read(_ id: UUID) async throws -> Submission {
        let result: Submission = try await call(Wire.read, id: id)
        guard result.id == id, result.manifest.id == id else { throw FeedbackError.integrity }
        return result
    }

    /// Read receiver screening results after submission, including pending evidence.
    public func privacy(_ id: UUID) async throws -> [PrivacyCheck] {
        try await call(Wire.privacy, id: id)
    }

    /// Fetch one complete attachment and check it against the declaration.
    public func download(_ artifact: Artifact, from id: UUID) async throws -> Data {
        let bytes = try await request(Wire.download, id: id, part: artifact.id)
        try artifact.verify(bytes)
        return bytes
    }

    /// Permanently remove this receiver's copy after the caller confirms deletion.
    public func excise(_ id: UUID) async throws {
        _ = try await request(Wire.excise, "DELETE", id: id)
    }

    /// List the most recent submissions visible to this receiver.
    public func history() async throws -> [Submission] { try await call(Wire.history) }
    /// Append a follow-up without modifying the original declaration.
    public func append(_ note: Note, to id: UUID) async throws -> Note {
        guard validText(note.message, limit: 16384) else { throw FeedbackError.invalid }
        let result: Note = try await call(Wire.addNote, "POST", id: id, body: JSONEncoder().encode(note))
        guard result.id == note.id, result.message == note.message else { throw FeedbackError.integrity }
        return result
    }
    /// Resume a declared artifact. The progress callback receives acknowledged byte counts.
    public func upload(_ data: Data, artifact: Artifact, to id: UUID,
                       progress: @Sendable (Int) -> Void = { _ in }) async throws {
        try artifact.verify(data)
        let current = try await read(id)
        guard let state = current.transfers.first(where: { $0.id == artifact.id }),
              current.manifest.artifacts.contains(where: {
                  $0.id == artifact.id && $0.sha256 == artifact.sha256 && $0.size == artifact.size
              }), (0...data.count).contains(state.offset), state.complete == (state.offset == data.count)
        else { throw FeedbackError.invalid }
        var start = state.offset
        while start < data.count {
            let end = min(data.count, start + Wire.chunkBytes)
            let result: Transfer = try await call(Wire.upload, "PUT", id: id, part: artifact.id,
                offset: start, body: data.subdata(in: (data.startIndex + start)..<(data.startIndex + end)))
            guard result.offset == end, result.id == artifact.id, result.complete == (end == data.count) else { throw FeedbackError.integrity }
            start = end
            progress(start)
        }
    }
}
