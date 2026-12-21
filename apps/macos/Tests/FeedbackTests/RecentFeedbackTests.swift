import AppKit
import XCTest
import UFB
@testable import Feedback

final class RecentFeedbackTests: XCTestCase {
    @MainActor
    func testReferenceUsesEightLowercaseCharacters() throws {
        let id = try XCTUnwrap(UUID(uuidString: "0A1B2C3D-217A-431E-980F-F1E16F534135"))
        XCTAssertEqual(ReportReference(id: id).short, "0a1b2c3d")
        let history = HistorySelection()
        history.entries = [SentFeedback(try Manifest(id: id, message: "Example"))]
        history.search = "0a1b2c3d"
        XCTAssertEqual(history.matches.map(\.id), [id])
    }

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

    @MainActor
    func testHistorySearchUsesLocalTextAndNamesOnly() throws {
        let history = HistorySelection()
        let file = Artifact(name: "Proof.png", mediaType: "image/png", data: Data("excluded".utf8))
        let match = SentFeedback(try Manifest(message: "Second line", subject: "Résumé", artifacts: [file]))
        history.entries = [SentFeedback(try Manifest(message: "Other")), match]
        for query in [" resume ", "LINE", "proof", match.id.uuidString.lowercased()] {
            history.search = query
            XCTAssertEqual(history.matches.map(\.id), [match.id])
        }
        history.search = "excluded"
        XCTAssertTrue(history.matches.isEmpty)
        history.search = ""
        XCTAssertEqual(history.matches.count, 2)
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

    func testLegacyAndInvalidDestinations() throws {
        let approval = try XCTUnwrap(Approval(arguments: [
            "UFBPort": "57704", "UFBApprovalDirectory": "/tmp/unused"
        ]))
        let json = #"{"id":"11111111-1111-1111-1111-111111111111","message":"Sent","date":1,"files":[]}"#
        let legacy = try JSONDecoder().decode(SentFeedback.self, from: Data(json.utf8))
        XCTAssertNil(legacy.endpoint(approval: nil))
        XCTAssertEqual(legacy.endpoint(approval: approval), approval.endpoint)
        let invalid = json.dropLast() + #","port":"1234@example.com"}"#
        let entry = try JSONDecoder().decode(SentFeedback.self, from: Data(invalid.utf8))
        XCTAssertNil(entry.endpoint(approval: approval))
        let other = LocalTransport.endpoint(port: "12345")
        let sent = SentFeedback(try Manifest(message: "Test"), destination: other)
        XCTAssertEqual(sent.endpoint(approval: approval), other)
    }

    func testPreviewFormats() async throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        guard case .image(let image) = await AttachmentPreview.decode(png, mediaType: "image/png"),
              case .unavailable = await AttachmentPreview.decode(Data([0, 1]), mediaType: "application/octet-stream"),
              case .unavailable = await AttachmentPreview.decode(Data([1]), mediaType: "image/png")
        else { return XCTFail("Unexpected preview") }
        XCTAssertEqual(image.width, 1)
        let prefix = String(repeating: "a", count: 65535)
        let bytes = Data((prefix + "🧪").utf8)
        guard case .text(let text, true) = await AttachmentPreview.decode(bytes, mediaType: "text/plain")
        else { return XCTFail("Expected bounded UTF-8 preview") }
        XCTAssertEqual(text, prefix)
    }
}
