import XCTest
@testable import UFB

final class ReportTests: XCTestCase {
    let id = UUID(uuidString: "192E61C0-5FC0-482A-A038-E660781455F2")!

    func testMarkdown() throws {
        let report = try Report(id: id, message: "Hi\n", fields: [
            "version": "2.10", "app": "no", "subject": "", "time": "2026-12-22T09:00:00Z",
            "Board size": "\"3\"\\\n\u{85}\u{2028}🎧",
        ])
        XCTAssertEqual(report.markdown, #"""
            ---
            ufb: "2026.12.22"
            id: "192e61c0-5fc0-482a-a038-e660781455f2"
            time: "2026-12-22T09:00:00Z"
            app: "no"
            version: "2.10"
            "Board size": "\"3\"\\\n\u0085\u2028🎧"
            ---
            Hi

            """#)
        XCTAssertNil(report.fields["subject"])
    }

    func testRejects() throws {
        XCTAssertThrowsError(try Report())
        XCTAssertThrowsError(try Report(message: " \n", files: ["extra/file": Data()]))
        XCTAssertThrowsError(try Report(message: "Hi", fields: ["id": "1"]))
        for path in ["feedback.md", "/x", "attachments/../x", "attachments/a/b", "a\\b", "a\nb", "a//b", "",
                     "data/" + String(repeating: "x", count: 256)] {
            XCTAssertThrowsError(try Report(message: "Hi", files: [path: Data()]), path)
        }
        XCTAssertThrowsError(try Report(message: "Hi", files: ["data/A": Data(), "data/a": Data()]))
        XCTAssertThrowsError(try Report(message: "Hi", files: ["extra": Data(), "extra/a": Data()]))
        XCTAssertNoThrow(try Report(files: ["attachments/empty.txt": Data()]))
    }

    func testAttachmentPaths() {
        let long = String(repeating: "é", count: 200)
        XCTAssertEqual(Report.attachmentPaths([
            "Screenshot 12.png", "screenshot 12.PNG", "a/b:c.txt", "..hidden. ", "CON.txt", "", "e\u{301}", "\u{e9}",
            "a (2).txt", "a.txt", "A.txt", long + ".png", "\r\n",
        ]), [
            "Screenshot 12.png", "screenshot 12 (2).PNG", "a-b-c.txt", "hidden", "_CON.txt", "file", "e\u{301}",
            "\u{e9} (2)", "a (2).txt", "a.txt", "A (3).txt", String(repeating: "é", count: 125) + ".png", "--",
        ].map { "attachments/" + $0 })
    }

    func testPlace() {
        XCTAssertEqual(Report.place("attachments/50% #1 (2).PNG", label: "a [1]\r\nb"),
                       "![a \\[1\\]  b](<attachments/50%25 %231 (2).PNG>)")
        XCTAssertEqual(Report.place("attachments/clip.mov"), "[clip.mov](<attachments/clip.mov>)")
    }

    func testWithoutFiles() throws {
        let report = try Report(id: id, files: ["attachments/a.log": Data("abc".utf8)])
        let first = try report.withoutFiles()
        XCTAssertEqual(first.markdown, try report.withoutFiles().markdown)
        XCTAssertTrue(first.markdown.hasSuffix("""
            files:
              - path: "attachments/a.log"
                later: "true"
                sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
                size: "3"
            ---

            """))
    }

    func testScreening() throws {
        let result = try Report(message: "Mail sam@example.org", files: [
            "attachments/a.log": Data("password=hunter2".utf8), "attachments/b.png": Data([0, 1]),
            "attachments/c.txt": Data("Fine".utf8),
        ]).screened()
        XCTAssertEqual(result.findings, ["feedback.md": ["email"], "attachments/a.log": ["credential"]])
        XCTAssertEqual(result.unchecked, ["attachments/b.png"])
    }

    func testComments() throws {
        let data = try FileComment.encode([
            FileComment(file: "attachments/a.png", comment: "Here", point: .init(x: 0.25, y: 0.5)),
            FileComment(file: "attachments/a.mov", comment: "Then", start: 0, end: 1500),
        ])
        let root = try JSONSerialization.jsonObject(with: data) as? NSDictionary
        XCTAssertEqual(root, ["comments": [
            ["file": "attachments/a.png", "comment": "Here", "region": ["x": 0.25, "y": 0.5]],
            ["file": "attachments/a.mov", "comment": "Then", "time": ["start": "0ms", "end": "1500ms"]],
        ]])
        XCTAssertThrowsError(try FileComment(file: "a", comment: " "))
        XCTAssertThrowsError(try FileComment(file: "a", comment: "x", point: .init(x: 1, y: 0)))
        XCTAssertThrowsError(try FileComment(file: "a", comment: "x", start: 5, end: 5))
        XCTAssertThrowsError(try FileComment(file: "a", comment: "x", end: 5))
    }

    /// swift/interop.py reads this with the Python SDK.
    func testExport() throws {
        let paths = Report.attachmentPaths(["../../🎧.txt", "50% [1].png"])
        let report = try Report(id: id, message: "First\n\n" + Report.place(paths[1]) + "\n\nThen\n",
                                fields: ["app": "Swift", "Odd: name": "\u{7f}\"\\\t🎧"],
                                files: [paths[0]: Data("abc".utf8), paths[1]: Data([0, 255, 128]),
                                        FileComment.path: FileComment.encode([
                                            FileComment(file: paths[1], comment: "Here", point: .init(x: 0, y: 0.1)),
                                        ])])
        let archive = try report.archive()
        XCTAssertEqual(archive, try report.archive())
        guard let folder = ProcessInfo.processInfo.environment["UFB_SWIFT_REPORTS"] else { return }
        try archive.write(to: URL(fileURLWithPath: folder).appendingPathComponent("report.ufb"))
        try report.withoutFiles().markdown.write(
            to: URL(fileURLWithPath: folder).appendingPathComponent("feedback.md"), atomically: true, encoding: .utf8)
    }
}
