import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class DraftStoreTests: XCTestCase {
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var root: URL { scratch.appendingPathComponent("Drafts") }
    private var store: DraftStore { DraftStore(directory: root) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: scratch)
    }

    func testIndependentDraftsAndSelection() throws {
        let first = UUID(), second = UUID()
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertNil(try store.selected())
        var draft = Draft()
        draft.title = FeedbackTitle(text: "Title only")
        try store.save(draft, id: first, port: "")
        try store.select(first)
        XCTAssertEqual(try store.selected(), first)
        let other = Draft(message: "Second")
        try store.save(other, id: second, port: "1")
        XCTAssertEqual(try store.entries().map(\.title), ["Second", "Title only"])
        XCTAssertEqual(try store.selected(), first)
        try store.select(nil)
        XCTAssertNil(try store.selected())
        try store.delete(second)
        try store.delete(second)
        XCTAssertEqual(try store.entries().map(\.id), [first])
        XCTAssertEqual(try store.load(first).draft.title?.text, "Title only")
    }

    func testAttachmentReuseAndSafeRetry() throws {
        let source = scratch.appendingPathComponent("Recording.mp4")
        let bytes = Data("Synthetic bytes".utf8)
        try bytes.write(to: source)
        let id = UUID()
        var draft = Draft()
        draft.message = "One"
        draft.app = SelectedApp(name: "Demo", version: "2")
        try draft.add([source])
        let capture = try Evidence(SelectedFile(url: source, remaining: 100), isRecording: true)
        draft.append([capture])
        draft.notes = [FileNote(file: capture.id, comment: "Freezes", startMS: 10)]
        try FileManager.default.removeItem(at: source)
        let first = try store.save(draft, id: id, port: "1234")
        XCTAssertEqual(first.fileCount, 2)
        XCTAssertTrue(first.matches("recording"))
        XCTAssertTrue(first.matches("ONE"))
        XCTAssertFalse(first.matches("Synthetic bytes"))
        let folder = root.appendingPathComponent(id.uuidString)
        let file = folder.appendingPathComponent(capture.id.uuidString)
        func attributes(_ url: URL) throws -> [FileAttributeKey: Any] {
            try FileManager.default.attributesOfItem(atPath: url.path)
        }
        XCTAssertEqual(try attributes(root)[.posixPermissions] as? Int, 0o700)
        XCTAssertTrue(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        XCTAssertEqual(try attributes(file)[.posixPermissions] as? Int, 0o600)
        let inode = try XCTUnwrap(attributes(file)[.systemFileNumber] as? UInt64)
        let original = draft.id
        draft.message = "Two"
        draft.title = FeedbackTitle(text: "Playback", generated: true)
        try store.save(draft, id: id, port: "1234", retry: true)
        XCTAssertEqual(try attributes(file)[.systemFileNumber] as? UInt64, inode)
        let loaded = try store.load(id)
        XCTAssertTrue(loaded.retry)
        XCTAssertEqual(loaded.port, "1234")
        XCTAssertNotEqual(loaded.draft.id, original)
        XCTAssertEqual(loaded.draft.id, draft.id)
        XCTAssertEqual(loaded.draft.files.map(\.id), draft.files.map(\.id))
        XCTAssertEqual(loaded.draft.files.map(\.isRecording), [false, true])
        XCTAssertEqual(loaded.draft.files.map(\.bytes), [bytes, bytes])
        XCTAssertEqual(try loaded.draft.review().report, try draft.review().report)
        draft.remove(capture.id)
        try store.save(draft, id: id, port: "1234")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(try store.load(id).retry)
    }

    func testReportingAppIsIndependentOfOptionalAppAndFrozenForRetry() throws {
        let current = try Draft(message: "Report").review().report
        XCTAssertEqual(current.fields, ["via": "Feedback for macOS \(ReportingApp.current.version)"])

        let previous = ReportingApp(name: "Earlier client", version: "0.0.4")
        for producer in [previous, nil] {
            let id = UUID()
            let draft = Draft(producer: producer, message: "Report", app: SelectedApp(name: "Example app"))
            try store.save(draft, id: id, port: "1234", retry: true)
            var restored = try store.load(id).draft
            let retry = try restored.review().report
            XCTAssertEqual(retry.id, draft.id)
            XCTAssertEqual(retry.fields["app"], "Example app")
            XCTAssertEqual(retry.fields["via"], producer?.via)
            restored.message = "Revised report"
            XCTAssertNotEqual(restored.id, draft.id)
            XCTAssertEqual(restored.producer, .current)
        }
    }

    func testRefusesCorruptAttachmentsAndUnsafeWrites() throws {
        let source = scratch.appendingPathComponent("demo.txt")
        try Data("Hello".utf8).write(to: source)
        var draft = Draft(message: "Original")
        try draft.add([source])
        let id = UUID()
        try store.save(draft, id: id, port: "1234")
        draft.message = "Changed"
        XCTAssertThrowsError(try store.save(draft, id: id, port: "invalid", retry: true))
        XCTAssertEqual(try store.load(id).draft.message, "Original")
        let file = root.appendingPathComponent(id.uuidString).appendingPathComponent(draft.files[0].id.uuidString)
        try Data("Other".utf8).write(to: file)
        XCTAssertThrowsError(try store.load(id))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: source)
        XCTAssertThrowsError(try store.load(id))
        XCTAssertThrowsError(try store.save(draft, id: id, port: "1234"))
        try store.delete(id)
        XCTAssertEqual(try Data(contentsOf: source), Data("Hello".utf8))
    }
}
