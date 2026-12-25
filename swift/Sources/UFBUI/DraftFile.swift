import CryptoKit
import Foundation
import UFB

/// What a draft knows about a file besides its contents. The ID stays on this device.
@_spi(Apps) public struct FileInfo: Codable, Equatable, Sendable {
    public let id: UUID
    public let name, mediaType, sha256: String
    public let size: Int

    public init(id: UUID = UUID(), name: String, mediaType: String, data: Data) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        sha256 = data.sha256
        size = data.count
    }
}

@_spi(Apps) public extension Data {
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

@_spi(Apps) public protocol DraftFile: Identifiable where ID == UUID {
    var info: FileInfo { get }
    var bytes: Data { get }
    /// A clip of the screen that this app made.
    var isRecording: Bool { get }
}

@_spi(Apps) public extension DraftFile {
    var isRecording: Bool { false }
    var isMedia: Bool { info.mediaType.hasPrefix("image/") || info.mediaType.hasPrefix("video/") }
}

/// A file in a draft.
@_spi(Apps) public struct Attachment: Codable, DraftFile, Sendable {
    public let info: FileInfo
    public let bytes: Data
    public var id: UUID { info.id }

    public init(info: FileInfo, bytes: Data) {
        self.info = info
        self.bytes = bytes
    }
}

/// A comment on a picture, video or recording. Points are fractions of the picture as displayed.
@_spi(Apps) public struct FileNote: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let file: UUID
    public let comment: String
    public var x, y: Double?
    public var startMS, endMS: Int?

    public init(id: UUID = UUID(), file: UUID, comment: String, x: Double? = nil, y: Double? = nil,
                startMS: Int? = nil, endMS: Int? = nil) {
        self.id = id
        self.file = file
        self.comment = comment
        self.x = x
        self.y = y
        self.startMS = startMS
        self.endMS = endMS
    }
}

/// A draft whose message and comments refer to its own files.
@_spi(Apps) public protocol MessageDraft {
    associatedtype File: DraftFile
    var message: String { get set }
    var files: [File] { get }
    var notes: [FileNote] { get set }
}

@_spi(Apps) public extension MessageDraft {
    var commentCounts: [UUID: Int] { Dictionary(notes.map { ($0.file, 1) }, uniquingKeysWith: +) }

    /// The files’ paths in the report. Two files with one name get different paths.
    var paths: [UUID: String] {
        Dictionary(uniqueKeysWithValues: zip(files.map(\.id), UFB.Report.attachmentPaths(files.map(\.info.name))))
    }

    /// Write the draft in the format that other tools read.
    func written(id: UUID, fields: [String: String]) throws -> UFB.Report {
        let paths = paths
        var contents = Dictionary(uniqueKeysWithValues: files.map { (paths[$0.id]!, $0.bytes) })
        let comments = try notes.compactMap { note in
            try paths[note.file].map { path in
                try FileComment(file: path, comment: note.comment,
                                point: note.x.flatMap { x in note.y.map { FileComment.Point(x: x, y: $0) } },
                                start: note.startMS, end: note.endMS)
            }
        }
        if !comments.isEmpty { contents[FileComment.path] = try FileComment.encode(comments) }
        let text = document.written(paths: paths).trimmingCharacters(in: .whitespacesAndNewlines)
        return try UFB.Report(id: id, message: text, fields: fields, files: contents)
    }
}
