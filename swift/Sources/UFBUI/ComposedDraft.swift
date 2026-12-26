import Foundation
import ImageIO
import UFB
import UniformTypeIdentifiers

/// Why a file couldn’t join a draft.
@_spi(Apps) public struct FileLimit: LocalizedError {
    public init() {}
    public var errorDescription: String? {
        "Choose up to \(FileLimit.count) nonempty files totaling at most 16 MiB, with names up to 128 characters."
    }

    static let count = 16
    static let bytes = 16 << 20
}

/// A draft that someone writes in the shared form.
@_spi(Apps) public protocol ComposedDraft: MessageDraft where File == Attachment {
    var files: [Attachment] { get set }
    var subject: FeedbackTitle? { get set }
    /// What the person calls themselves, or “anonymous”. Mostly nil.
    var from: String? { get set }
    var secrecy: Secrecy? { get set }
    /// Whether a photo keeps its location, where the person decided about it here. The rules say for the rest.
    var keepsLocation: [UUID: Bool]? { get set }
    /// Whether it went out, so nothing in it can change.
    var isSettled: Bool { get }
}

// MARK: Files

@_spi(Apps) public extension ComposedDraft {
    var remaining: Int { FileLimit.bytes - files.reduce(0) { $0 + $1.bytes.count } }

    /// Nothing that anyone could send.
    var isEmpty: Bool { files.isEmpty && message.allSatisfy(\.isWhitespace) }

    /// Nothing to keep: no words, files or subject. A suggested subject doesn’t count.
    var isBlank: Bool {
        isEmpty && (subject?.generated == true || subject?.text.allSatisfy(\.isWhitespace) != false)
    }

    mutating func attach(_ bytes: Data, name: String, type: String) throws {
        guard !isSettled, files.count < FileLimit.count, !bytes.isEmpty, bytes.count <= remaining,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= 128 else { throw FileLimit() }
        files.append(Attachment(info: FileInfo(name: name, mediaType: type, data: bytes), bytes: bytes))
    }

    mutating func attachImage(_ bytes: Data, name: String) throws {
        guard bytes.count <= remaining, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetCount(source) > 0, let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image) else { throw FileLimit() }
        try attach(bytes, name: "\(name).\(type.preferredFilenameExtension ?? "img")",
                   type: type.preferredMIMEType ?? "application/octet-stream")
    }

    mutating func attach(contentsOf url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: remaining + 1) ?? Data()
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        try attach(data, name: url.lastPathComponent, type: type ?? "application/octet-stream")
    }

    mutating func remove(_ file: Attachment) {
        forget(file.id)
        files.removeAll { $0.id == file.id }
    }

    // Stage the entire paste so a failed item never leaves a partial selection.
    @MainActor func pastedImages(_ providers: [NSItemProvider]) async throws -> [Attachment] {
        guard !isSettled, providers.count <= FileLimit.count - files.count else { throw FileLimit() }
        var draft = self
        for provider in providers {
            guard let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }) else {
                throw FileLimit()
            }
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: FileLimit()) }
                }
            }
            try draft.attachImage(data, name: "Pasted image \(draft.files.count + 1)")
        }
        return Array(draft.files.dropFirst(files.count))
    }
}

@_spi(Apps) public extension Attachment {
    // A display name is a label, never a path for writing the file.
    var exportName: String {
        let name = info.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:"))
        guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 255,
              name.rangeOfCharacter(from: forbidden) == nil else {
            let suffix = UTType(mimeType: info.mediaType)?.preferredFilenameExtension ?? "bin"
            return "Attachment-\(id.uuidString).\(suffix)"
        }
        return name
    }
}

// MARK: Passwords and keys

@_spi(Apps) public extension ComposedDraft {
    /// Values from everything the person typed.
    var secrets: [String] {
        let document = document
        return Secrets.values(in: [subject?.value ?? "", document.opening] + document.blocks.map(\.text) + [from ?? ""] + notes.map(\.comment))
    }

    /// Call this from the message’s `didSet`, so the marks keep what they replaced.
    mutating func followRemovals(from old: String) {
        let new = message
        guard new.contains(Secrets.mark) || old.contains(Secrets.mark) else { return }
        var changed = secrecy ?? Secrecy()
        changed.removals.follow(old, new)
        secrecy = changed
    }

    /// Call this once the mark is in the message.
    mutating func noteRemoval(of value: String, at location: Int, after id: UUID?) {
        let index = index(ofMarkAt: location, after: id)
        secrecy?.removals.note(value, at: index)
    }

    /// Stop asking about a value.
    mutating func keepSecret(_ value: String) {
        secrecy = secrecy ?? Secrecy()
        secrecy?.kept.insert(value)
    }

    /// What a mark in the message replaced, if this device still knows.
    func original(at location: Int, after id: UUID?) -> String? {
        let index = index(ofMarkAt: location, after: id), originals = secrecy?.removals.originals ?? []
        return originals.indices.contains(index) ? originals[index] : nil
    }

    /// Takes a value out of everything the person typed.
    mutating func removeSecret(_ value: String) {
        guard !value.isEmpty, !Secrets.mark.contains(value) else { return }
        for id in [nil] + document.blocks.map({ Optional($0.id) }) {
            while true {
                let text = document.text(after: id) as NSString, range = text.range(of: value)
                guard range.location != NSNotFound else { break }
                setText(text.replacingCharacters(in: range, with: Secrets.mark), after: id)
                noteRemoval(of: value, at: range.location, after: id)
            }
        }
        func clean(_ text: String) -> String { text.replacingOccurrences(of: value, with: Secrets.mark) }
        if let title = subject, title.text.contains(value) { subject = FeedbackTitle(text: clean(title.text)) }
        if let name = from, name.contains(value) { from = clean(name) }
        if notes.contains(where: { $0.comment.contains(value) }) {
            notes = notes.map {
                FileNote(id: $0.id, file: $0.file, comment: clean($0.comment), x: $0.x, y: $0.y, startMS: $0.startMS, endMS: $0.endMS)
            }
        }
    }
}

// MARK: Before sending

@_spi(Apps) public extension ComposedDraft {
    func keepsLocation(_ file: Attachment, rule: Choice) -> Bool { keepsLocation?[file.id] ?? (rule == .always) }

    /// Photos that leave without their location.
    @MainActor func located(_ rule: Choice) -> Set<UUID> {
        isSettled ? [] : Set(files.filter { PhotoLocation.isIn($0) && !keepsLocation($0, rule: rule) }.map(\.id))
    }

    /// Photos lose their location here, wherever the message and comments have them.
    mutating func removeLocations(from located: Set<UUID>) throws {
        for (index, file) in files.enumerated() where located.contains(file.id) {
            let clean = try PhotoLocation.removed(from: file)
            files[index] = Attachment(info: clean.info, bytes: clean.bytes)
            refer(to: clean.info.id, insteadOf: file.id)
        }
    }

    /// What only the person can say about the content, wherever it goes.
    /// - Parameter findings: What ``Report/screened()`` found in the finished report.
    func contentQuestions(_ findings: [String: [String]]) -> [SendQuestion] {
        var questions = [SendQuestion]()
        if let missing = MissingAttachment.check(message: message, mediaTypes: files.map(\.info.mediaType)) {
            questions.append(.missing(missing))
        }
        questions += secrets.filter { secrecy?.kept.contains($0) != true }.map(SendQuestion.secret)
        let paths = paths
        for file in files {
            guard let path = paths[file.id], findings[path]?.contains(where: { $0 != "email" }) == true else { continue }
            questions.append(.secretFile(file.info.name))
        }
        return questions
    }
}
