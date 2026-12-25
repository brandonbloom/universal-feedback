import AppKit
import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

/// Adding to a report after it was sent.
final class ReplyTests: XCTestCase {
    private func directory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private let file = Evidence(name: "sample.png", mediaType: "image/png", "image bytes")
    private let app = SelectedApp(name: "Sample", version: "1.0")

    func testUnsentItemsLeaveOneByOneAndKeepTheirAge() async throws {
        let store = LeftOutStore(directory: directory()), report = UUID(), sent = Date(timeIntervalSinceNow: -20 * 86400)
        try await store.keep(LeftOut(screenshot: file, app: app), for: report, since: sent)
        let kept = await store.items(for: report)
        XCTAssertEqual(kept?.screenshot?.id, file.id)
        XCTAssertEqual(kept?.screenshot?.bytes, file.bytes)
        XCTAssertEqual(kept?.app, app)
        var reply = Draft()
        reply.append([file])
        try await store.remove(reply, from: report)
        let left = await store.items(for: report)
        XCTAssertNil(left?.screenshot)
        XCTAssertEqual(left?.app, app)
        // Ten more days make thirty.
        try await store.prune(keeping: [report], now: Date(timeIntervalSinceNow: 9 * 86400))
        let recent = await store.items(for: report)
        XCTAssertNotNil(recent)
        try await store.prune(keeping: [report], now: Date(timeIntervalSinceNow: 11 * 86400))
        let old = await store.items(for: report)
        XCTAssertNil(old)
    }

    func testUnsentItemsGoWithTheirReport() async throws {
        let store = LeftOutStore(directory: directory()), listed = UUID(), dropped = UUID()
        for report in [listed, dropped] { try await store.keep(LeftOut(app: app), for: report) }
        try await store.prune(keeping: [listed])
        let kept = await store.items(for: listed), gone = await store.items(for: dropped)
        XCTAssertNotNil(kept)
        XCTAssertNil(gone)
        try await store.keep(LeftOut(), for: listed)
        let cleared = await store.items(for: listed)
        XCTAssertNil(cleared)
    }

    @MainActor
    private func leftOut(_ change: (Composer) -> Void) async throws -> LeftOut? {
        let model = Composer()
        model.configureReceiver(port: "57704", approval: nil)
        model.suggestion = app
        model.capture.showPreview(file)
        model.draft.title = FeedbackTitle(text: "Example")
        model.draft.message = "Example"
        change(model)
        var result: LeftOut?
        model.didSend = { _, _ in result = model.leftOut }
        let connection = Connection { request in
            request.httpMethod == "POST"
                ? try answer(request, ["report": "/reports/1"], status: 201)
                : try answer(request, ["send": ["url": "/feedback"]])
        }
        await model.sendDraft(connection: connection) {}
        return result
    }

    @MainActor
    func testADraftRemembersWhatItStillOffered() async throws {
        let undecided = try await leftOut { _ in }
        XCTAssertEqual(undecided?.screenshot?.id, file.id)
        XCTAssertNil(undecided?.app, "The rule for app details starts at Always")
        let without = try await leftOut { $0.includesAppDetails = false }
        XCTAssertEqual(without?.app, app)
        let dismissed = try await leftOut { $0.capture.excludeSuggestion(from: $0) }
        XCTAssertEqual(dismissed?.screenshot?.id, file.id)
        let used = try await leftOut {
            $0.capture.addSuggestion(to: $0)
            $0.includesAppDetails = true
        }
        XCTAssertEqual(used?.isEmpty, true)
        // A file that was in the draft and came out again is gone.
        let removed = try await leftOut {
            $0.capture.addSuggestion(to: $0)
            $0.remove(self.file)
        }
        XCTAssertNil(removed?.screenshot)
        let security = try await leftOut { $0.draft.security = true }
        XCTAssertNil(security)
    }

    @MainActor
    func testRepliesStayWithTheirReport() async throws {
        _ = NSApplication.shared
        let folder = directory(), leftOut = LeftOutStore(directory: folder.appendingPathComponent("Unsent"))
        let recent = RecentFeedback(directory: folder)
        recent.replying = Replying(composer: Composer(), store: DraftStore(directory: folder.appendingPathComponent("Answers")), leftOut: leftOut)
        let first = try Draft(message: "First").review()
        recent.record(SentFeedback(first))
        let reply = try Draft(message: "", files: [file]).review()
        recent.replied(to: first.report.id, reply)
        recent.replied(to: first.report.id, reply)
        let entry = try XCTUnwrap(RecentFeedback(directory: folder).entries.first)
        XCTAssertEqual(entry.message, "First")
        XCTAssertEqual(entry.replies?.count, 1)
        XCTAssertEqual(entry.reply(reply.report.id.uuidString.lowercased())?.files, ["sample.png"])
        XCTAssertNil(entry.reply("another"))
    }

    func testSentFilesStayWithTheirMessage() async throws {
        let store = SentStore(directory: directory()), report = UUID(), reply = UUID(), words = UUID()
        var draft = Draft(message: "Example", files: [file])
        draft.notes = [FileNote(file: file.id, comment: "Here")]
        try await store.keep(draft, for: report)
        try await store.keep(Draft(files: [file]), for: reply)
        try await store.keep(Draft(message: "Only words"), for: words)
        let found = await store.files(for: [report, reply, words])
        XCTAssertEqual(Set(found.keys), [report, reply])
        XCTAssertEqual(found[report]?.files.first?.id, file.id)
        XCTAssertEqual(found[report]?.files.first?.bytes, file.bytes)
        XCTAssertEqual(found[report]?.comments, [file.id: 1])
        try await store.prune(keeping: [reply])
        let left = await store.files(for: [report, reply])
        XCTAssertEqual(Array(left.keys), [reply])
    }

    @MainActor
    func testSentFilesGoWithTheirReport() async throws {
        _ = NSApplication.shared
        let folder = directory(), recent = RecentFeedback(directory: folder)
        let first = try Draft(message: "First").review(), reply = try Draft(files: [file]).review()
        recent.record(SentFeedback(first))
        recent.replied(to: first.report.id, reply)
        let store = SentStore(directory: folder.appendingPathComponent("Sent"))
        func waits(until there: Bool) async throws {
            for _ in 0..<200 {
                if await store.files(for: [reply.report.id]).isEmpty != there { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail(there ? "Not kept" : "Not deleted")
        }
        try await waits(until: true)
        recent.clear()
        try await waits(until: false)
    }

    @MainActor
    func testOpeningAReplyLeavesTheKeyboardAlone() async throws {
        let model = Composer(), store = DraftStore(directory: directory())
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1:57704/reports/1"))
        let first = Question(report: UUID(), address: address, title: "First", text: "")
        let second = Question(report: UUID(), address: address, title: "Second", text: "")
        let opened = await model.openAnswer(to: first, in: store, focusing: false)
        XCTAssertTrue(opened)
        XCTAssertNil(model.cursor.focus)
        model.draft.message = "Unfinished"
        let switched = await model.openAnswer(to: second, in: store, focusing: false)
        XCTAssertTrue(switched)
        XCTAssertEqual(model.draft.message, "")
        let back = await model.openAnswer(to: first, in: store, focusing: false)
        XCTAssertTrue(back)
        XCTAssertEqual(model.draft.message, "Unfinished")
        XCTAssertEqual(model.question, first)
    }

    @MainActor
    func testPastingIntoAnOpenReport() throws {
        let board = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { board.releaseGlobally() }
        let model = Composer()
        board.clearContents()
        board.setString("Words", forType: .string)
        XCTAssertFalse(model.pasteFiles(from: board))
        board.clearContents()
        board.setData(sampleScreenshot(rows: 2), forType: .png)
        XCTAssertTrue(model.pasteFiles(from: board))
        XCTAssertEqual(model.draft.files.count, 1)
    }
}
