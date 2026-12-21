import XCTest
import UFB
@testable import Feedback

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
        draft.app = "Demo"
        try draft.add([source])
        let capture = try Evidence(SelectedFile(url: source, remaining: 100), isRecording: true)
        draft.append([capture])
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
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(try encoder.encode(loaded.draft.review().manifest), try encoder.encode(draft.review().manifest))
        draft.remove(capture.id)
        try store.save(draft, id: id, port: "1234")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(try store.load(id).retry)
    }

    func testReportingAppIsIndependentOfOptionalAppAndFrozenForRetry() throws {
        let current = try Draft(message: "Report").review().manifest
        XCTAssertEqual(current.reportingApp, "Feedback for macOS")
        XCTAssertEqual(current.reportingAppVersion, ReportingApp.current.version)
        XCTAssertNil(current.app)

        let previous = ReportingApp(name: "Earlier client", version: "0.0.4")
        for producer in [previous, nil] {
            let id = UUID()
            let draft = Draft(producer: producer, message: "Report", app: "Example app")
            try store.save(draft, id: id, port: "1234", retry: true)
            var restored = try store.load(id).draft
            let retry = try restored.review().manifest
            XCTAssertEqual(retry.id, draft.id)
            XCTAssertEqual(retry.app, "Example app")
            XCTAssertEqual(retry.reportingApp, producer?.name)
            XCTAssertEqual(retry.reportingAppVersion, producer?.version)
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
