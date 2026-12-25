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

struct Evidence: DraftFile, Sendable {
    let info: FileInfo
    let bytes: Data
    let isRecording: Bool
    var id: UUID { info.id }

    init(info: FileInfo, bytes: Data, isRecording: Bool = false) {
        self.info = info
        self.bytes = bytes
        self.isRecording = isRecording
    }

    init(image: Data, name: String) throws {
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type == .png || type == .tiff,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw Problem("Could not read the clipboard image.")
        }
        isRecording = false
        bytes = image
        info = FileInfo(name: name + (type == .png ? ".png" : ".tiff"),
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
        info = FileInfo(name: file.name, mediaType: file.mime, data: data)
    }
}

struct ReportingApp: Codable, Sendable, Equatable {
    let name: String
    let version: String
    var via: String { "\(name) \(version)" }

    static let current: Self = {
        // The SwiftPM executable has no app bundle. Use the marketing version
        // from project.yml there, never the version of a test or preview host.
        let bundle = Bundle.main
        let version = bundle.bundleIdentifier == "com.fulbloom.ufb.mac"
            ? bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String : nil
        return Self(name: "Feedback for macOS", version: version ?? "0.1.0")
    }()
}

/// The app that the feedback is about.
struct SelectedApp: Codable, Sendable, Equatable {
    let name: String
    var version: String?
    var text: String { [name, version].compactMap { $0 }.joined(separator: " ") }
}

struct Draft: MessageDraft, Sendable {
    // An unchanged submission keeps its original producer across upgrades,
    // including the absence of these fields in older drafts.
    private(set) var id = UUID() { didSet { producer = .current } }
    // Local routing only. Never include a receiver in the report.
    var originalPort: String?
    private(set) var producer: ReportingApp? = .current
    var title: FeedbackTitle? { didSet { id = UUID() } }
    var message = "" {
        didSet {
            if title?.generated == true, MessageDocument.words(message) != MessageDocument.words(oldValue) { title = nil }
            id = UUID()
        }
    }
    var app: SelectedApp? { didSet { id = UUID() } }
    /// The person says that this is about a security problem.
    var security = false { didSet { id = UUID() } }
    /// What the person calls themselves, or “anonymous”. Mostly nil.
    var from: String? { didSet { id = UUID() } }
    /// Whether an email carries the signature, if this draft differs from Settings. The report never says.
    var signed: Bool?
    /// The app that a rule may add when the draft goes out. The report never says that it was only offered.
    var offeredApp: SelectedApp?
    /// Whether a photo keeps its location, where the person decided for this draft.
    var keepsLocation: [UUID: Bool] = [:] { didSet { id = UUID() } }
    private(set) var files: [Evidence] = [] { didSet { id = UUID() } }
    var notes: [FileNote] = [] { didSet { id = UUID() } }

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
        forget(id)
        files.removeAll { $0.id == id }
    }

    /// The draft as it leaves this Mac. The one in the form keeps its originals.
    func outgoing(app: SelectedApp?, withoutLocation: Set<UUID>) throws -> Draft {
        var copy = self
        var changes = [String]()
        if app != self.app {
            copy.app = app
            changes.append("app \(app?.text ?? "")")
        }
        for (index, file) in files.enumerated() where withoutLocation.contains(file.id) {
            let clean = try PhotoLocation.removed(from: file)
            copy.files[index] = clean
            copy.message = copy.message.replacingOccurrences(of: "artifacts/\(file.id.uuidString.lowercased())",
                                                             with: "artifacts/\(clean.id.uuidString.lowercased())")
            copy.notes = copy.notes.map { note in
                note.file != file.id ? note : FileNote(id: note.id, file: clean.id, comment: note.comment, x: note.x, y: note.y,
                                                       startMS: note.startMS, endMS: note.endMS)
            }
            changes.append("location \(file.id)")
        }
        copy.title = title
        // The same draft and choices are the same report, so sending again can’t make a second one.
        copy.id = changes.isEmpty ? id : UUID(from: ([id.uuidString] + changes).joined(separator: "\n"))
        copy.producer = producer
        return copy
    }

    var fields: [String: String] {
        var fields = [String: String]()
        fields["subject"] = title?.value
        fields["from"] = from
        fields["app"] = app?.name
        fields["version"] = app?.version
        fields["via"] = producer?.via
        if security { fields["security"] = "yes" }
        return fields
    }

    func review() throws -> ReviewedDraft {
        guard message.unicodeScalars.count <= 16384 else { throw Problem("Limit feedback to 16,384 characters.") }
        return ReviewedDraft(draft: self, report: try written(id: id, fields: fields))
    }
}

/// A draft that no longer changes, and the report that leaves this Mac.
struct ReviewedDraft: Sendable {
    let draft: Draft
    let report: Report

    /// Send to a receiver on this Mac. Sending again after a failure is safe.
    func send(to endpoint: URL, using connection: Connection,
              stored: @Sendable (Delivery) async -> Void) async throws -> Delivery {
        let site = try await Site.find(endpoint.absoluteString, using: connection)
        guard let destination = site.send, LocalReceiver.owns(destination.url, at: endpoint) else {
            throw Problem("This receiver sends feedback somewhere else. Choose another destination.")
        }
        let delivery = try await connection.send(report, to: destination, stored: stored)
        guard delivery.missing.isEmpty else { throw Problem("Receiver has not confirmed all attachments.") }
        return delivery
    }
}

extension ReviewedDraft {
    /// Answer the team. The answer joins the conversation about the first report.
    func answer(_ question: Question, using connection: Connection,
                stored: @Sendable (Delivery) async -> Void) async throws -> Delivery {
        let delivery = try await connection.send(report, to: Site.Destination(url: question.address, later: true), stored: stored)
        guard delivery.missing.isEmpty else { throw Problem("Receiver has not confirmed all attachments.") }
        return delivery
    }
}

/// A typed port always means this Mac.
enum LocalReceiver {
    static func endpoint(port: String) -> URL? {
        guard let number = UInt16(port), number > 0, String(number) == port else { return nil }
        return URL(string: "http://127.0.0.1:\(number)")
    }

    static func owns(_ url: URL, at endpoint: URL) -> Bool {
        url.scheme == endpoint.scheme && url.host == endpoint.host && url.port == endpoint.port
    }
}
