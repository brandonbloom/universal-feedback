import AppKit
import XCTest
import UFB
@testable import Feedback

final class RecentFeedbackTests: XCTestCase {
    @MainActor
    func testMenuAndLocalRetention() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = RecentFeedback(directory: directory)
        let menu = NSMenu()
        let composer = Composer()
        var opens = 0
        history.install(in: menu, composer: composer) { opens += 1 }
        let content = try XCTUnwrap(history.content)
        XCTAssertEqual(content.actionTitle, "Compose Feedback…")
        content.openDraft()
        XCTAssertEqual(opens, 1)
        composer.draft.message = "Unsent"
        let draftID = composer.draft.id
        let open = try XCTUnwrap(menu.item(withTitle: "Open…"))
        XCTAssertEqual(open.keyEquivalent, "o")
        XCTAssertTrue(open.target === history)
        let recent = try XCTUnwrap(menu.item(withTitle: "Recent Feedback")?.submenu)
        XCTAssertEqual(recent.items.first?.title, "No sent feedback")
        for index in 0...10 {
            composer.didSend?(try Manifest(message: "Test \(index)\nnext"))
        }
        XCTAssertEqual(recent.items.first?.title, "Test 10 next")
        let file = Artifact(name: "sample.png", mediaType: "image/png", data: Data("image bytes".utf8))
        let report = try Manifest(artifacts: [file])
        composer.didSend?(report)
        composer.didSend?(report)
        XCTAssertEqual(recent.items.first?.title, "sample.png")
        XCTAssertEqual(content.actionTitle, "Resume Draft")
        content.openDraft()
        XCTAssertEqual(opens, 2)
        XCTAssertTrue(content.composer === composer)
        XCTAssertEqual(composer.draft.id, draftID)
        XCTAssertEqual(composer.draft.message, "Unsent")
        let loaded = RecentFeedback(directory: directory)
        XCTAssertEqual(loaded.entries.count, 10)
        XCTAssertEqual(loaded.entries.first?.id, report.id)
        XCTAssertEqual(loaded.entries.last?.message, "Test 2\nnext")
        let url = directory.appendingPathComponent("recent.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains(file.sha256))
        history.clear()
        XCTAssertTrue(RecentFeedback(directory: directory).entries.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(composer.draft.message, "Unsent")
    }

    @MainActor
    func testSelectionTracksLocalHistory() async throws {
        let history = HistorySelection()
        let first = SentFeedback(try Manifest(message: "First"))
        let second = SentFeedback(try Manifest(message: "Second"))
        history.entries = [second, first]
        XCTAssertEqual(history.selected?.id, second.id)
        history.selection = first.id
        XCTAssertEqual(history.selected?.message, "First")
        history.entries = [SentFeedback(try Manifest(message: "Third")), second, first]
        XCTAssertEqual(history.selected?.id, first.id)
        history.entries = [second]
        XCTAssertEqual(history.selected?.id, second.id)
        history.entries = []
        XCTAssertNil(history.selection)
    }

    func testImportRequiresMatchingLocalMessage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let approval = try XCTUnwrap(Approval(arguments: [
            "UFBPort": "57704", "UFBApprovalDirectory": directory.path
        ]))
        let original = try Manifest(message: "Original")
        XCTAssertNil(SentFeedback(verified: original, directory: directory))
        try approval.record(original)
        XCTAssertEqual(SentFeedback(verified: original, directory: directory)?.message, "Original")
        let changed = try Manifest(id: original.id, message: "Changed")
        XCTAssertNil(SentFeedback(verified: changed, directory: directory))
    }
}
