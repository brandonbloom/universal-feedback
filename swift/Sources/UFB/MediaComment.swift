import Foundation

/// A comment on an image, video or audio artifact. Positions are fractions of
/// the displayed frame. A range ends just before endMS.
public struct MediaComment: Sendable {
    public private(set) var id = UUID()
    public let artifactID: UUID
    public let comment: String
    public let x, y: Double?
    public let startMS, endMS: Int?

    /// Omit both coordinates for the entire frame and both times for the whole file.
    public init(artifactID: UUID, comment: String, x: Double? = nil, y: Double? = nil,
                startMS: Int? = nil, endMS: Int? = nil) {
        self.artifactID = artifactID
        self.comment = comment
        self.x = x
        self.y = y
        self.startMS = startMS
        self.endMS = endMS
    }

    /// Resolve each target against the final inventory before preparing a retryable report.
    public static func attachment(_ comments: [MediaComment], for artifacts: [Artifact]) throws
        -> (artifact: Artifact, data: Data) {
        guard (1...256).contains(comments.count), Set(comments.map(\.id)).count == comments.count else { throw FeedbackError.invalid }
        let entries = try comments.map { try $0.entry(in: artifacts) }
        let data = try JSONSerialization.data(withJSONObject: [
            "$schema": "https://brandonbloom.github.io/universal-feedback/spec/\(Wire.version)/annotations.schema.json",
            "comments": entries
        ])
        return (Artifact(name: "annotations.json", mediaType: "application/json", data: data,
                         profile: "annotations"), data)
    }

    /// Read the point and millisecond subset produced by attachment. Preserve
    /// unsupported documents unchanged instead of discarding unknown fields.
    public static func read(_ data: Data) throws -> [MediaComment] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root.count == 2, root["$schema"] as? String == "https://brandonbloom.github.io/universal-feedback/spec/\(Wire.version)/annotations.schema.json",
              let rows = root["comments"] as? [[String: Any]], (1...256).contains(rows.count)
        else { throw FeedbackError.invalid }
        var seen = Set<UUID>()
        func millis(_ value: Any?) throws -> Int {
            guard let text = value as? String, text.hasSuffix("ms"),
                  let n = Int(text.dropLast(2)), (0...9_007_199_254_740_991).contains(n),
                  text == "\(n)ms" else { throw FeedbackError.invalid }
            return n
        }
        return try rows.map { row in
            guard Set(row.keys).isSubset(of: ["id", "artifactId", "comment", "time", "region"]),
                  let id = UUID(uuidString: row["id"] as? String ?? ""), seen.insert(id).inserted,
                  let target = UUID(uuidString: row["artifactId"] as? String ?? ""),
                  let text = row["comment"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.unicodeScalars.count <= 4096 else { throw FeedbackError.invalid }
            var x, y: Double?
            var start, end: Int?
            if let raw = row["region"] {
                guard let object = raw as? [String: Any] else { throw FeedbackError.invalid }
                let region = try JSONDecoder().decode([String: Double].self,
                    from: JSONSerialization.data(withJSONObject: object))
                guard region.count == 2, let a = region["x"], let b = region["y"],
                      (0..<1).contains(a), (0..<1).contains(b) else { throw FeedbackError.invalid }
                x = a
                y = b
            }
            if let raw = row["time"] {
                guard let time = raw as? [String: String], Set(time.keys).isSubset(of: ["start","end"])
                else { throw FeedbackError.invalid }
                let first = try millis(time["start"])
                start = first
                if let last = time["end"] {
                    let n = try millis(last)
                    guard n > first else { throw FeedbackError.invalid }
                    end = n
                }
            }
            var result = MediaComment(artifactID: target, comment: text, x: x, y: y, startMS: start, endMS: end)
            result.id = id
            return result
        }
    }

    private func entry(in artifacts: [Artifact]) throws -> [String: Any] {
        let matches = artifacts.filter { $0.id == artifactID }
        guard matches.count == 1, let type = matches.first?.mediaType.split(separator: "/").first,
              ["image", "audio", "video"].contains(type),
              !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              comment.unicodeScalars.count <= 4096 else { throw FeedbackError.invalid }
        var entry: [String: Any] = ["id": id.uuidString.lowercased(),
                                    "artifactId": artifactID.uuidString.lowercased(), "comment": comment]
        if x != nil || y != nil {
            guard type != "audio", let x, let y, (0..<1).contains(x), (0..<1).contains(y)
            else { throw FeedbackError.invalid }
            entry["region"] = ["x": x, "y": y]
        }
        if startMS != nil || endMS != nil {
            let limit = 9_007_199_254_740_991
            guard type != "image", let startMS, (0...limit).contains(startMS)
            else { throw FeedbackError.invalid }
            var time = ["start": "\(startMS)ms"]
            if let endMS {
                guard endMS > startMS, endMS <= limit else { throw FeedbackError.invalid }
                time["end"] = "\(endMS)ms"
            }
            entry["time"] = time
        }
        return entry
    }
}
