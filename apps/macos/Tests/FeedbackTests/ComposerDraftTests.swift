import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class ComposerDraftTests: XCTestCase {
    private func directory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    @MainActor
    func testRestoreAndSwitchWithoutLosingUnsavedEdits() async throws {
        let store = DraftStore(directory: directory())
        let model = Composer()
        await model.restoreDrafts(from: store)
        let id = model.localID
        model.port = "57704"
        model.draft.message = "First"
        model.suggestion = SelectedApp(name: "Sample app")
        model.draft.title = FeedbackTitle(text: "First title")
        let created = await model.newDraft()
        XCTAssertTrue(created)
        XCTAssertNil(try store.selected())
        XCTAssertEqual(try store.entries().map(\.id), [id])
        let second = model.localID
        model.draft.message = "Second"
        let opened = await model.openDraft(id)
        XCTAssertTrue(opened)
        XCTAssertEqual(model.draft.message, "First")
        // The rule still adds the app after a trip through the disk, but the draft itself doesn’t hold it.
        XCTAssertNil(model.draft.app)
        XCTAssertEqual(model.includedApp?.name, "Sample app")
        XCTAssertEqual(try store.load(second).draft.message, "Second")
        model.draft.message = "Edited"
        let saved = await model.flushDraft()
        XCTAssertTrue(saved)
        XCTAssertFalse(model.needsSave)
        XCTAssertTrue(model.canRestartForUpdate)
        let restarted = Composer()
        await restarted.restoreDrafts(from: store)
        XCTAssertEqual(restarted.localID, id)
        XCTAssertEqual(restarted.draft.message, "Edited")
        XCTAssertEqual(restarted.draft.title?.text, "First title")
        XCTAssertEqual(restarted.port, "57704")
        await restarted.deleteDraft(second)
        XCTAssertEqual(restarted.draft.message, "Edited")
        XCTAssertEqual(restarted.draftEntries.map(\.id), [id])
        await restarted.deleteDraft(id)
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertFalse(restarted.hasDraft)
    }

    @MainActor
    func testAutosaveAndRemovingLastContent() async throws {
        let store = DraftStore(directory: directory())
        let model = Composer()
        await model.restoreDrafts(from: store)
        model.draft.message = "First"
        model.draft.message = "Latest"
        XCTAssertFalse(model.canRestartForUpdate)
        let deadline = ContinuousClock.now + .seconds(3)
        while model.needsSave, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(model.needsSave)
        XCTAssertEqual(try store.load(model.localID).draft.message, "Latest")
        model.draft.message = ""
        await model.flushDraft()
        XCTAssertTrue(try store.entries().isEmpty)
        XCTAssertNil(try store.selected())
    }

    @MainActor
    func testRetryAfterRestartAndOnlySuccessfulSendRemovesDraft() async throws {
        let store = DraftStore(directory: directory())
        let model = Composer()
        await model.restoreDrafts(from: store)
        model.port = "57704"
        model.draft.message = "Keep me"
        let first = model.localID
        await model.newDraft()
        model.draft.message = "Send me"
        model.draft.title = FeedbackTitle(text: "Title", generated: true)
        let retry = model.localID
        let submission = model.draft.id
        await model.sendDraft(connection: .offline) { XCTFail("No receipt") }
        XCTAssertTrue(try store.load(retry).retry)
        let restarted = Composer()
        await restarted.restoreDrafts(from: store)
        XCTAssertEqual(restarted.destination, LocalReceiver.endpoint(port: "57704"))
        XCTAssertEqual(restarted.report?.report.id, submission)
        XCTAssertEqual(restarted.report?.draft.title?.generated, true)
        var closed = false
        await restarted.sendDraft(connection: .working) { closed = true }
        XCTAssertTrue(closed)
        XCTAssertNil(try store.selected())
        XCTAssertEqual(try store.entries().map(\.id), [first])
        XCTAssertFalse(restarted.hasDraft)
    }

    @MainActor
    func testStorageFailureKeepsEditorAndBlocksDelivery() async throws {
        let path = directory()
        let store = DraftStore(directory: path)
        let model = Composer()
        await model.restoreDrafts(from: store)
        try Data([0]).write(to: path)
        model.port = "57704"
        model.draft.message = "Keep these edits"
        model.draft.title = FeedbackTitle(text: "Important")
        let saved = await model.flushDraft()
        XCTAssertFalse(saved)
        XCTAssertNotNil(model.draftError)
        let created = await model.newDraft()
        XCTAssertFalse(created)
        await model.sendDraft(connection: .working) { XCTFail("No durable retry copy") }
        XCTAssertEqual(model.draft.message, "Keep these edits")
        XCTAssertTrue(model.needsSave)
        XCTAssertFalse(model.sent)
    }
}

extension ComposerDraftTests {
    @MainActor
    func testShortcutSavesCurrentDraftWithoutSamplingTheScreen() async throws {
        let store = DraftStore(directory: directory())
        let model = Composer()
        await model.restoreDrafts(from: store)
        model.draft.message = "Original"
        model.port = "59990"
        let original = model.localID
        model.didStartDraft = { XCTFail("Unexpected screen capture") }
        let started = await model.startShortcutDraft("Dictated text")
        XCTAssertTrue(started)
        XCTAssertEqual(try store.load(original).draft.message, "Original")
        XCTAssertNotEqual(model.localID, original)
        XCTAssertEqual(model.port, "")
        XCTAssertEqual(model.draft.message, "Dictated text")
        XCTAssertNil(model.report)
        XCTAssertNil(model.receipt)
        model.busy = true
        let replaced = await model.startShortcutDraft("")
        XCTAssertFalse(replaced)
        XCTAssertEqual(model.draft.message, "Dictated text")
        _ = await model.flushDraft()
    }
}
