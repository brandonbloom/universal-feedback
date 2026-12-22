import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct SharedFile: Codable, Identifiable {
    var id = UUID()
    let name: String
    let type: String
    let size: Int
}

struct SharedDraft: Codable {
    var message = ""
    var files: [SharedFile] = []
}

enum ShareIssue: String, LocalizedError {
    case items = "Some items couldn’t be added. A draft holds up to 16 files totaling at most 16 MiB."
    case message = "Shorten the message to 16,384 characters or fewer."
    case storage = "Couldn’t save this draft. Copy your message and try again."
    var errorDescription: String? { rawValue }
}

// The share extension leaves drafts here. The app moves them into its private library when it opens.
struct SharedInbox {
    private static let declaration = "draft.json"
    let folder: URL

    init(folder: URL) { self.folder = folder }

    init?(bundleID: String? = Bundle.main.bundleIdentifier) {
        guard let bundleID, let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.group(bundleID)) else { return nil }
        folder = container.appending(path: "Shared")
    }

    // Both targets sign with AppGroup.entitlements, which uses the app's bundle ID.
    static func group(_ bundleID: String) -> String {
        "group." + (bundleID.hasSuffix(".share") ? String(bundleID.dropLast(6)) : bundleID)
    }

    // Moving the finished directory keeps the app from reading a partial draft.
    func add(_ draft: SharedDraft, staged: URL) throws {
        guard draft.message.unicodeScalars.count <= 16_384 else { throw ShareIssue.message }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var directory = folder
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        try JSONEncoder().encode(draft).write(to: staged.appending(path: Self.declaration),
                                              options: [.atomic, .completeFileProtection])
        try FileManager.default.moveItem(at: staged, to: folder.appending(path: UUID().uuidString))
    }

    // Oldest first, so the most recent share ends up on top of the library.
    func pending() throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
            .compactMap { url in UUID(uuidString: url.lastPathComponent).map { ($0, url) } }
            .map { ($0.0, try $0.1.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast) }
            .sorted { $0.1 < $1.1 }.map(\.0)
    }

    func load(_ id: UUID) throws -> SharedDraft {
        try JSONDecoder().decode(SharedDraft.self, from: Data(contentsOf: url(id).appending(path: Self.declaration)))
    }

    func bytes(_ file: SharedFile, in id: UUID) throws -> Data {
        try Data(contentsOf: url(id).appending(path: file.id.uuidString))
    }

    func remove(_ id: UUID) throws { try FileManager.default.removeItem(at: url(id)) }

    private func url(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }
}

// Copies files on disk without decoding them. Share extensions have a small memory limit.
struct SharedItems {
    let staging: URL
    private(set) var draft = SharedDraft()

    init(staging: URL = URL.temporaryDirectory.appending(path: UUID().uuidString)) throws {
        self.staging = staging
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    }

    func url(_ file: SharedFile) -> URL { staging.appending(path: file.id.uuidString) }

    mutating func remove(_ file: SharedFile) {
        try? FileManager.default.removeItem(at: url(file))
        draft.files.removeAll { $0.id == file.id }
    }

    mutating func add(_ provider: NSItemProvider) async throws {
        let types = provider.registeredContentTypes
        let isFile = types.contains { $0.conforms(to: .fileURL) }
        let media = types.first { $0.conforms(to: .image) } ?? types.first { $0.conforms(to: .movie) }
        if media == nil, !isFile {
            if types.contains(where: { $0.conforms(to: .url) }) {
                if let link: NSURL = try await object(provider) { append(link.absoluteString ?? "") }
                return
            }
            // A named provider is a text file rather than selected text.
            if provider.suggestedName == nil, types.contains(where: { $0.conforms(to: .plainText) }) {
                if let text: NSString = try await object(provider) { append(text as String) }
                return
            }
        }
        guard let type = media ?? types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) })
                ?? (isFile ? .fileURL : nil) else { throw ShareIssue.items }
        let id = UUID()
        let target = staging.appending(path: id.uuidString)
        let limit = (16 << 20) - draft.files.reduce(0) { $0 + $1.size }
        guard draft.files.count < 16 else { throw ShareIssue.items }
        do {
            var name: String?
            if type != .fileURL {
                name = try? await copyFile(provider, type: type, to: target, limit: limit)
            }
            // The screenshot editor can share an in-memory image. Its file representation is not an image file.
            if name == nil || type == .image && Self.imageType(target) == nil {
                try? FileManager.default.removeItem(at: target)
                name = try await copyItem(provider, type: type, to: target, limit: limit)
            }
            let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= limit else { throw ShareIssue.items }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
            let detected = media == nil ? nil : Self.imageType(target)
            let filename = Self.filename(name ?? "", type: detected ?? type, number: draft.files.count + 1)
            let kind = detected ?? UTType(filenameExtension: (filename as NSString).pathExtension) ?? type
            draft.files.append(SharedFile(id: id, name: filename,
                                          type: kind.preferredMIMEType ?? "application/octet-stream", size: size))
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw ShareIssue.items
        }
    }

    mutating func append(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !draft.message.contains(text) else { return }
        draft.message += (draft.message.isEmpty ? "" : "\n\n") + text
    }

    static func filename(_ name: String, type: UTType, number: Int) -> String {
        guard name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.unicodeScalars.count > 128 else {
            return name
        }
        let suffix = (name as NSString).pathExtension
        let known = suffix.isEmpty || suffix.count > 16 ? type.preferredFilenameExtension : suffix
        return "Shared file \(number)" + (known.map { "." + $0 } ?? "")
    }

    // Reads only the header.
    private static func imageType(_ url: URL) -> UTType? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
    }

    private func object<T: NSItemProviderReading>(_ provider: NSItemProvider) async throws -> T? {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: T.self) { value, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: value as? T) }
            }
        }
    }

    private func copyFile(_ provider: NSItemProvider, type: UTType, to target: URL, limit: Int) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { source, error in
                continuation.resume(with: Result {
                    // The system deletes the source when this handler returns.
                    guard let source else { throw error ?? ShareIssue.items }
                    try Self.copy(source, to: target, limit: limit)
                    return source.lastPathComponent
                })
            }
        }
    }

    private func copyItem(_ provider: NSItemProvider, type: UTType, to target: URL, limit: Int) async throws -> String {
        let item = try await provider.loadItem(forTypeIdentifier: type.identifier)
        if let source = item as? URL {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            try Self.copy(source, to: target, limit: limit)
            return source.lastPathComponent
        }
        if let image = item as? UIImage, let data = image.pngData(), data.count <= limit {
            try data.write(to: target)
            return "Shared image.png"
        }
        if let data = item as? Data, data.count <= limit {
            try data.write(to: target)
            return (provider.suggestedName ?? "Shared file") + (type.preferredFilenameExtension.map { "." + $0 } ?? "")
        }
        throw ShareIssue.items
    }

    private static func copy(_ source: URL, to target: URL, limit: Int) throws {
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard source.isFileURL, values.isRegularFile == true, let size = values.fileSize,
              size > 0, size <= limit else { throw ShareIssue.items }
        try FileManager.default.copyItem(at: source, to: target)
    }
}
