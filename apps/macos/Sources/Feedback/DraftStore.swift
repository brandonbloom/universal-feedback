import Foundation
import UFB
@_spi(Apps) import UFBUI

struct DraftEntry: Identifiable, Sendable {
    let id: UUID
    let title: String
    let modified: Date
    let retry: Bool
    let fileCount: Int
    var searchable: [String] = []
    var externalURL: URL?

    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) ||
            searchable.contains { $0.localizedStandardContains(query) }
    }
}

private extension Evidence {
    init(restoring info: FileInfo, bytes: Data, isRecording: Bool) throws {
        guard info.size == bytes.count, info.sha256 == bytes.sha256
        else { throw Problem("Saved attachment is incomplete or damaged.") }
        self.init(info: info, bytes: bytes, isRecording: isRecording && info.mediaType == "video/mp4")
    }
}

// The caller serializes access. A stable local directory holds one editable
// draft even when an edit changes the submission ID.
struct DraftStore: Sendable {
    private struct Part: Codable {
        let artifact: FileInfo
        let isRecording: Bool
    }

    private struct Record: Codable {
        let submission: UUID
        let producer: ReportingApp?
        let title: FeedbackTitle?
        let message: String
        let app, version: String?
        let port: String
        let originalPort: String?
        /// Empty when the person had not finished choosing a destination.
        let email: String?
        let retry: Bool
        let modified: Date
        let files: [Part]
        let notes: [FileNote]?
        var security: Bool?
        var from: String?
        var signed: Bool?
        var offeredApp: SelectedApp?
        var keepsLocation: [String: Bool]?
        var externalURL: URL?

        func entry(_ id: UUID) -> DraftEntry {
            let text = title?.value ?? MessageDocument.words(message).trimmingCharacters(in: .whitespacesAndNewlines)
            let label = text.isEmpty ? files.first?.artifact.name ?? "No subject" : text
            return DraftEntry(id: id, title: String(label.prefix(100)).split(whereSeparator: \.isWhitespace)
                .joined(separator: " "), modified: modified, retry: retry, fileCount: files.count,
                searchable: [title?.value ?? "", message] + files.map { $0.artifact.name },
                externalURL: security == true ? nil : externalURL)
        }
    }

    private let directory: URL
    private let metadataLimit = 1 << 20
    private var manager: FileManager { .default }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("com.fulbloom.ufb.mac/Drafts")) {
        self.directory = directory
    }

    private func privateDirectory(_ url: URL, create: Bool) throws {
        if create && !manager.fileExists(atPath: url.path) {
            try manager.createDirectory(at: url, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        }
        let attributes = try manager.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.ownerAccountID] as? UInt32 == getuid(),
              attributes[.posixPermissions] as? Int == 0o700
        else { throw Problem("The drafts folder must be private.") }
    }

    private func prepare() throws {
        try privateDirectory(directory, create: true)
        var root = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
    }

    func selected() throws -> UUID? {
        let marker = directory.appendingPathComponent("selected")
        guard manager.fileExists(atPath: directory.path) else { return nil }
        try privateDirectory(directory, create: false)
        guard manager.fileExists(atPath: marker.path) else { return nil }
        let data = try read(marker, limit: 36)
        guard let id = UUID(uuidString: String(decoding: data, as: UTF8.self))
        else { throw Problem("Invalid draft selection.") }
        return manager.fileExists(atPath: directory.appendingPathComponent(id.uuidString).path) ? id : nil
    }

    /// The selected draft, and when it was last changed or opened.
    func selection() throws -> (id: UUID, since: Date)? {
        guard let id = try selected() else { return nil }
        let marker = directory.appendingPathComponent("selected")
        return (id, try manager.attributesOfItem(atPath: marker.path)[.modificationDate] as? Date ?? .distantPast)
    }

    func select(_ id: UUID?) throws {
        try prepare()
        let marker = directory.appendingPathComponent("selected")
        if let id {
            try write(Data(id.uuidString.utf8), to: marker)
        } else if manager.fileExists(atPath: marker.path) {
            try manager.removeItem(at: marker)
        }
    }

    private func read(_ url: URL, limit: Int) throws -> Data {
        let attributes = try manager.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size > 0, size <= limit
        else { throw Problem("Invalid saved draft file.") }
        return try Data(contentsOf: url)
    }

    private func write(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".saving-" + UUID().uuidString)
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? manager.removeItem(at: temporary) }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private func record(in folder: URL) throws -> Record {
        try privateDirectory(folder, create: false)
        let data = try read(folder.appendingPathComponent("draft.json"), limit: metadataLimit)
        return try JSONDecoder().decode(Record.self, from: data)
    }

    /// Only a receiver on this Mac, a tracker or GitHub recognizes a report that it already has.
    private static func takesRetry(_ external: URL?, port: String) -> Bool {
        external.map { ["https", DestinationPlugin.github.scheme].contains($0.scheme) } ?? (LocalReceiver.endpoint(port: port) != nil)
    }

    func entries() throws -> [DraftEntry] {
        guard manager.fileExists(atPath: directory.path) else { return [] }
        try privateDirectory(directory, create: false)
        return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .compactMap { folder -> DraftEntry? in
                guard let id = UUID(uuidString: folder.lastPathComponent),
                      id.uuidString == folder.lastPathComponent else { return nil }
                do { return try record(in: folder).entry(id) }
                catch {
                    return DraftEntry(id: id, title: "Unreadable draft", modified: .distantPast,
                                      retry: false, fileCount: 0)
                }
            }.sorted { $0.modified > $1.modified }
    }

    @discardableResult
    func save(_ draft: Draft, id: UUID, port: String, email: String? = nil, externalURL: URL? = nil, retry: Bool = false,
              modified: Date = Date()) throws -> DraftEntry {
        if retry {
            guard Self.takesRetry(externalURL, port: port) else { throw Problem("Invalid retry destination.") }
            _ = try draft.review()
        }
        let record = Record(submission: draft.id, producer: draft.producer, title: draft.title, message: draft.message, app: draft.app?.name,
                            version: draft.app?.version,
                            port: port, originalPort: draft.originalPort, email: email, retry: retry, modified: modified,
                            files: draft.files.map { Part(artifact: $0.info, isRecording: $0.isRecording) },
                            notes: draft.notes, security: draft.security, from: draft.from, signed: draft.signed, offeredApp: draft.offeredApp,
                            keepsLocation: Dictionary(uniqueKeysWithValues: draft.keepsLocation.map { ($0.key.uuidString, $0.value) }),
                            externalURL: externalURL)
        let data = try JSONEncoder().encode(record)
        guard data.count <= metadataLimit else { throw Problem("Draft text is too long to save.") }
        try prepare()
        let folder = directory.appendingPathComponent(id.uuidString)
        try privateDirectory(folder, create: true)

        // Evidence is immutable. Publish the new metadata only after all new
        // files are complete, then remove files the new snapshot dropped.
        for file in draft.files {
            let path = folder.appendingPathComponent(file.id.uuidString)
            if manager.fileExists(atPath: path.path) {
                let attributes = try manager.attributesOfItem(atPath: path.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      attributes[.size] as? Int == file.bytes.count else {
                    throw Problem("Saved attachment changed unexpectedly.")
                }
            } else {
                try write(file.bytes, to: path)
            }
        }
        try write(data, to: folder.appendingPathComponent("draft.json"))
        let keep = Set(draft.files.map { $0.id.uuidString })
        for name in try manager.contentsOfDirectory(atPath: folder.path)
            where (UUID(uuidString: name) != nil && !keep.contains(name)) || name.hasPrefix(".saving-") {
            try manager.removeItem(at: folder.appendingPathComponent(name))
        }
        return record.entry(id)
    }

    func load(_ id: UUID) throws -> (draft: Draft, port: String, email: String?, externalURL: URL?, retry: Bool) {
        try privateDirectory(directory, create: false)
        let folder = directory.appendingPathComponent(id.uuidString)
        let saved = try record(in: folder)
        guard saved.files.count <= 16, Set(saved.files.map { $0.artifact.id }).count == saved.files.count
        else { throw Problem("Invalid saved attachments.") }
        var remaining = 128 << 20
        let files = try saved.files.map { part in
            let bytes = try read(folder.appendingPathComponent(part.artifact.id.uuidString), limit: remaining)
            remaining -= bytes.count
            return try Evidence(restoring: part.artifact, bytes: bytes, isRecording: part.isRecording)
        }
        let draft = Draft(id: saved.submission, originalPort: saved.originalPort ?? saved.port, producer: saved.producer,
                          title: saved.title, message: saved.message,
                          app: saved.app.map { SelectedApp(name: $0, version: saved.version) },
                          security: saved.security ?? false, from: saved.from, signed: saved.signed, offeredApp: saved.offeredApp,
                          keepsLocation: Dictionary(uniqueKeysWithValues: (saved.keepsLocation ?? [:]).compactMap { key, keeps in
                              UUID(uuidString: key).map { ($0, keeps) }
                          }),
                          files: files, notes: saved.notes ?? [])
        if saved.retry {
            guard Self.takesRetry(saved.externalURL, port: saved.port) else { throw Problem("Invalid retry destination.") }
            _ = try draft.review()
        }
        return (draft, saved.port, saved.email.map { EmailMessage.address($0) ?? "" }, saved.externalURL, saved.retry)
    }

    func delete(_ id: UUID) throws {
        guard manager.fileExists(atPath: directory.path) else { return }
        try privateDirectory(directory, create: false)
        let folder = directory.appendingPathComponent(id.uuidString)
        guard manager.fileExists(atPath: folder.path) else { return }
        try privateDirectory(folder, create: false)
        try manager.removeItem(at: folder)
    }
}
