import AppKit
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class RecentFeedbackTests: XCTestCase {
    private func sent(_ message: String, id: UUID = UUID(), subject: String? = nil, files: [Evidence] = []) throws -> ReviewedDraft {
        try Draft(id: id, title: subject.map { FeedbackTitle(text: $0) }, message: message, files: files).review()
    }

    @MainActor
    func testReferenceUsesEightLowercaseCharacters() throws {
        let id = try XCTUnwrap(UUID(uuidString: "0A1B2C3D-217A-431E-980F-F1E16F534135"))
        XCTAssertEqual(ReportReference(id: id).short, "0a1b2c3d")
        let history = HistorySelection()
        history.entries = [SentFeedback(try sent("Example", id: id))]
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
        history.install(in: menu, composer: composer, actions: DraftActions(popOut: { opens += 1 }))
        let content = try XCTUnwrap(history.content)
        content.actions.popOut()
        XCTAssertEqual(opens, 1)
        composer.draft.message = "Unsent"
        let draftID = composer.draft.id
        let open = try XCTUnwrap(menu.item(withTitle: "Show All Feedback"))
        XCTAssertEqual(open.keyEquivalent, "o")
        XCTAssertTrue(open.target === history)
        let recent = try XCTUnwrap(menu.item(withTitle: "Recent Feedback")?.submenu)
        XCTAssertEqual(recent.items.first?.title, "No sent feedback")
        for index in 0...10 {
            composer.didSend?(try sent("Test \(index)\nnext"), nil)
        }
        XCTAssertEqual(recent.items.first?.title, "Test 10 next")
        let file = Evidence(name: "sample.png", mediaType: "image/png", "image bytes")
        let report = try sent("", files: [file])
        composer.didSend?(report, nil)
        composer.didSend?(report, nil)
        XCTAssertEqual(recent.items.first?.title, "sample.png")
        XCTAssertTrue(content.composer === composer)
        XCTAssertEqual(composer.draft.id, draftID)
        XCTAssertEqual(composer.draft.message, "Unsent")
        let loaded = RecentFeedback(directory: directory)
        XCTAssertEqual(loaded.entries.count, 10)
        XCTAssertEqual(loaded.entries.first?.id, report.report.id)
        XCTAssertEqual(loaded.entries.last?.message, "Test 2\nnext")
        let url = directory.appendingPathComponent("recent.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains(file.info.sha256))
        history.clear()
        XCTAssertTrue(RecentFeedback(directory: directory).entries.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(composer.draft.message, "Unsent")
    }

    /// Sending from the feedback window leaves the person at what they sent.
    @MainActor
    func testSendingShowsTheReportInPlaceOfTheDraft() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recent = RecentFeedback(directory: directory)
        recent.install(in: NSMenu(), composer: Composer(), actions: DraftActions())
        let history = try XCTUnwrap(recent.content?.history)
        let first = SentFeedback(try sent("First")), second = SentFeedback(try sent("Second"))
        recent.record(first)
        recent.record(second)
        XCTAssertEqual(history.selection, first.id)
        history.writing = true
        let third = SentFeedback(try sent("Third"))
        recent.record(third)
        XCTAssertFalse(history.writing)
        XCTAssertEqual(history.selected?.id, third.id)
    }

    @MainActor
    func testSelectionTracksLocalHistory() async throws {
        let history = HistorySelection()
        let first = SentFeedback(try sent("First"))
        let second = SentFeedback(try sent("Second"))
        history.entries = [second, first]
        XCTAssertEqual(history.selected?.id, second.id)
        history.selection = first.id
        XCTAssertEqual(history.selected?.message, "First")
        history.entries = [SentFeedback(try sent("Third")), second, first]
        XCTAssertEqual(history.selected?.id, first.id)
        history.entries = [second]
        XCTAssertEqual(history.selected?.id, second.id)
        history.entries = []
        XCTAssertNil(history.selection)
    }

    @MainActor
    func testHistorySearchUsesLocalTextAndNamesOnly() throws {
        let history = HistorySelection()
        let file = Evidence(name: "Proof.png", mediaType: "image/png", "excluded")
        let match = SentFeedback(try sent("Second line", subject: "Résumé", files: [file]))
        history.entries = [SentFeedback(try sent("Other")), match]
        for query in [" resume ", "LINE", "proof", match.id.uuidString.lowercased()] {
            history.search = query
            XCTAssertEqual(history.matches.map(\.id), [match.id])
        }
        history.search = "excluded"
        XCTAssertTrue(history.matches.isEmpty)
        history.search = ""
        XCTAssertEqual(history.matches.count, 2)
    }

    func testOlderEntriesKeepTheirSummary() throws {
        let json = #"{"id":"11111111-1111-1111-1111-111111111111","message":"Sent","date":1,"files":[],"port":"57704"}"#
        let entry = try JSONDecoder().decode(SentFeedback.self, from: Data(json.utf8))
        XCTAssertEqual(entry.title, "Sent")
        XCTAssertNil(entry.report)
    }

    func testPagesStayOnThisMac() throws {
        let endpoint = try XCTUnwrap(LocalReceiver.endpoint(port: "57704"))
        for (address, owned) in [("http://127.0.0.1:57704/reports/1/page", true), ("http://127.0.0.1:57705/", false),
                                 ("https://127.0.0.1:57704/", false), ("http://example.org:57704/", false)] {
            XCTAssertEqual(LocalReceiver.owns(try XCTUnwrap(URL(string: address)), at: endpoint), owned, address)
        }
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
