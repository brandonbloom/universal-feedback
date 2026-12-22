import Foundation
import ImageIO
import UniformTypeIdentifiers
import UFB

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// Hold the file open before a screenshot drag source can unlink its temporary URL.
struct SelectedFile: Sendable {
    let handle: FileHandle
    let name: String
    let size: Int
    let mime: String

    init(url: URL, remaining: Int) throws {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size > 0, size <= remaining else {
            throw Problem("Choose nonempty regular files totaling at most 128 MiB.")
        }
        self.size = size
        name = url.lastPathComponent
        guard name.unicodeScalars.count <= 128, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Problem("Use a filename of 1–128 characters without control characters.")
        }
        handle = try FileHandle(forReadingFrom: url)
        mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType?.lowercased() ?? "application/octet-stream"
    }
}

struct Evidence: Identifiable, Sendable {
    let artifact: Artifact
    let bytes: Data
    let isRecording: Bool
    var id: UUID { artifact.id }

    init(image: Data, name: String) throws {
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type == .png || type == .tiff,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw Problem("Could not read the clipboard image.")
        }
        isRecording = false
        bytes = image
        artifact = Artifact(name: name + (type == .png ? ".png" : ".tiff"),
                            mediaType: type == .png ? "image/png" : "image/tiff", data: image)
    }

    init(_ file: SelectedFile) throws { try self.init(file, isRecording: false) }

    init(_ file: SelectedFile, isRecording: Bool) throws {
        self.isRecording = isRecording
        let handle = file.handle
        let size = file.size
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: size + 1), data.count == size else {
            throw Problem("File changed while reading. Select it again.")
        }
        bytes = data
        artifact = Artifact(name: file.name, mediaType: file.mime, data: data)
    }
}

struct ReportingApp: Codable, Sendable, Equatable {
    let name: String
    let version: String

    static let current: Self = {
        // The SwiftPM executable has no app bundle. Use the marketing version
        // from project.yml there, never the version of a test or preview host.
        let bundle = Bundle.main
        let version = bundle.bundleIdentifier == "com.fulbloom.ufb.mac"
            ? bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String : nil
        return Self(name: "Feedback for macOS", version: version ?? "0.1.0")
    }()
}

struct Draft: MessageDraft, Sendable {
    // An unchanged submission keeps its original producer across upgrades,
    // including the absence of these fields in older drafts.
    private(set) var id = UUID() { didSet { producer = .current } }
    // Local routing only. Never include a receiver in the portable manifest.
    var originalPort: String?
    private(set) var producer: ReportingApp? = .current
    var title: FeedbackTitle? { didSet { id = UUID() } }
    var message = "" {
        didSet {
            if title?.generated == true, MessageDocument.words(message) != MessageDocument.words(oldValue) { title = nil }
            id = UUID()
        }
    }
    var app: String? { didSet { id = UUID() } }
    private(set) var files: [Evidence] = [] { didSet { id = UUID() } }

    private func capacity(for count: Int) throws -> Int {
        guard files.count + count <= 16 else { throw Problem("Choose up to 16 files.") }
        return (128 << 20) - files.reduce(0) { $0 + $1.bytes.count }
    }

    func captureLimit(count: Int) throws -> Int {
        guard count > 0 else { throw Problem("Nothing was captured.") }
        let limit = min(try capacity(for: count), ScreenCapture.maxBytes)
        guard limit > 0 else { throw Problem("Remove a file to make room for the capture.") }
        return limit
    }

    mutating func addCaptured(_ captured: [Evidence]) throws {
        let limit = try captureLimit(count: captured.count)
        guard captured.reduce(0, { $0 + $1.bytes.count }) <= limit else {
            throw Problem("Capture too large. Choose a smaller area or a shorter clip.")
        }
        files += captured
    }

    mutating func addImage(_ data: Data) throws {
        guard try data.count <= capacity(for: 1) else { throw Problem("Choose files totaling at most 128 MiB.") }
        try files.append(Evidence(image: data, name: "Screenshot-" + UUID().uuidString))
    }

    func openFiles(_ urls: [URL]) throws -> [SelectedFile] {
        var remaining = try capacity(for: urls.count)
        return try urls.map { url in
            let file = try SelectedFile(url: url, remaining: remaining)
            remaining -= file.size
            return file
        }
    }

    mutating func add(_ urls: [URL]) throws {
        files += try openFiles(urls).map(Evidence.init)
    }

    mutating func append(_ additions: [Evidence]) {
        files += additions
    }

    mutating func remove(_ id: UUID) {
        unplace(id)
        files.removeAll { $0.id == id }
    }

    func review() throws -> Report {
        guard message.unicodeScalars.count <= 16384, (app?.unicodeScalars.count ?? 0) <= 128 else {
            throw Problem("Limit feedback to 16,384 characters and app context to 128.")
        }
        let manifest = try Manifest(id: id, message: message, subject: title?.value, subjectSource: title?.source,
                                    app: app, reportingApp: producer?.name, reportingAppVersion: producer?.version,
                                    artifacts: files.map(\.artifact))
        guard try JSONEncoder().encode(manifest).count <= 128 << 10 else {
            throw Problem("Shorten the message or filenames.")
        }
        return Report(manifest: manifest, files: files)
    }
}

struct Report: Sendable {
    let manifest: Manifest
    let files: [Evidence]

    func send(using client: Client, accepted: (Receipt) async -> Void) async throws {
        let limits = try await client.capabilities()
        guard limits.ufb == Wire.version else { throw Problem("Receiver uses another UFB version.") }
        if !files.isEmpty {
            guard limits.features.contains("offset-upload"),
                  limits.maxBytes >= files.reduce(0, { $0 + $1.bytes.count }),
                  limits.chunkBytes >= min(1 << 20, files.map({ $0.bytes.count }).max() ?? 0)
            else { throw Problem("Receiver cannot accept these files. Save a bundle instead.") }
        }
        let receipt = try await client.submit(manifest)
        await accepted(receipt)
        guard !files.isEmpty else { return }
        for file in files {
            try await client.upload(file.bytes, artifact: file.artifact, to: receipt.id)
        }
        let state = try await client.read(receipt.id)
        guard state.id == receipt.id, files.allSatisfy({ file in
            state.transfers.contains { $0.id == file.id && $0.complete && $0.offset == file.bytes.count }
        }) else { throw Problem("Receiver has not confirmed all attachments.") }
    }
}

// Keep a typed loopback destination even when the server responds with a redirect.
final class LocalTransport: NSObject, Transport, URLSessionTaskDelegate {
    static func endpoint(port: String) -> URL? {
        guard let number = UInt16(port), number > 0, String(number) == port else { return nil }
        return URL(string: "http://127.0.0.1:\(number)")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func perform(_ request: URLRequest) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: self)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw FeedbackError.response(status) }
        return data
    }
}

extension Evidence: CommentFile {
    var info: Artifact { artifact }

    init(info: Artifact, bytes: Data) {
        self.artifact = info
        self.bytes = bytes
        self.isRecording = false
    }
}

extension Draft {
    mutating func setComments(_ notes: [MediaComment]) throws {
        files = try files.replacingComments(notes, limit: 128 << 20)
    }

    mutating func removeWithComments(_ file: Evidence) throws {
        let kept = try files.removing(file, limit: 128 << 20)
        unplace(file.id)
        files = kept
    }
}
