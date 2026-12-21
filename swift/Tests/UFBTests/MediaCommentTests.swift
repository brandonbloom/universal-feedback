import XCTest
import UFB

final class MediaCommentTests: XCTestCase {
    func testVideo() throws {
        let clip = Artifact(name: "clip.mp4", mediaType: "video/mp4", data: Data([1]))
        let note = MediaComment(artifactID: clip.id, comment: "Here", x: 0, y: 0.5, startMS: 0, endMS: 250)
        let file = try MediaComment.attachment([note], for: [clip])
        XCTAssertEqual(file.artifact.profile, "annotations")
        let restored = try XCTUnwrap(MediaComment.read(file.data).first)
        XCTAssertEqual(restored.id, note.id)
        XCTAssertEqual(restored.startMS, 0)
        XCTAssertEqual(restored.y, 0.5)
        XCTAssertThrowsError(try MediaComment.attachment([note, note], for: [clip]))
        let json = try JSONSerialization.jsonObject(with: file.data) as? [String: Any]
        let item = (json?["comments"] as? [[String: Any]])?.first
        XCTAssertEqual(item?["artifactId"] as? String, clip.id.uuidString.lowercased())
        XCTAssertEqual(item?["time"] as? [String: String], ["start": "0ms", "end": "250ms"])
        XCTAssertThrowsError(try MediaComment.attachment([note], for: []))
        for invalid in [MediaComment(artifactID: clip.id, comment: " ", startMS: 0),
                        MediaComment(artifactID: clip.id, comment: "x", startMS: 10, endMS: 10),
                        MediaComment(artifactID: clip.id, comment: "x", x: 1, y: 0)] {
            XCTAssertThrowsError(try MediaComment.attachment([invalid], for: [clip]))
        }
    }
}
