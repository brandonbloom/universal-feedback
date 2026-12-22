import Foundation

/// A comment on a picture, video or recording in a report.
///
/// Put the encoded comments in the report's files under ``path``.
public struct FileComment: Encodable, Sendable, Equatable {
    /// Where a report keeps its comments.
    public static let path = "data/annotations.json"

    /// A point as fractions of the picture as it is displayed, from the top left.
    public struct Point: Encodable, Sendable, Equatable {
        public let x, y: Double
        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    private struct Time: Encodable, Equatable {
        let start: String
        let end: String?
    }

    /// The path of the file in the report.
    public let file: String
    public let comment: String
    public let region: Point?
    private let time: Time?

    /// - Parameters:
    ///   - point: Omit it for a sound recording or for the whole picture.
    ///   - start: Milliseconds from the beginning. Omit it for a picture or the whole recording.
    ///   - end: Just after the last commented millisecond. Omit it for a single moment.
    public init(file: String, comment: String, point: Point? = nil, start: Int? = nil, end: Int? = nil) throws {
        guard comment.unicodeScalars.count <= 4096,
              !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw InvalidReport("Write a comment of up to 4,096 characters.")
        }
        if let point, !(0..<1).contains(point.x) || !(0..<1).contains(point.y) {
            throw InvalidReport("A comment’s place must be inside the picture.")
        }
        guard (start ?? 0) >= 0, end.map({ $0 > start ?? .max }) ?? true else {
            throw InvalidReport("A comment’s time must end after it starts.")
        }
        self.file = file
        self.comment = comment
        region = point
        time = start.map { Time(start: "\($0)ms", end: end.map { "\($0)ms" }) }
    }

    /// Return the contents of ``path``.
    public static func encode(_ comments: [FileComment]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(["comments": comments])
    }
}
