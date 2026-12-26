import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class MissingAttachmentTests: XCTestCase {
    func testOnlyMatchingMediaSatisfySpecificMentions() {
        func check(_ text: String, _ types: [String] = []) -> MissingAttachment? {
            MissingAttachment.check(message: text, mediaTypes: types)
        }
        XCTAssertEqual(check("See the SCREEN SHOTS.", ["text/plain"]), .screenshot)
        XCTAssertEqual(check("Screenshots and a screen recording", ["audio/mp4"]), .both)
        XCTAssertEqual(check("Attached video", ["image/png"]), .video)
        XCTAssertEqual(check("See my video", ["application/pdf"]), .video)
        XCTAssertEqual(check("Video attached", ["text/plain"]), .video)
        XCTAssertEqual(check("Check the attachments"), .file)
        XCTAssertNil(check("The video freezes"))
        XCTAssertNil(check("Unattached screenshotter"))
        XCTAssertNil(check("Attached log", ["text/plain"]))
        XCTAssertNil(check("Screen recording and screenshot", ["image/png", "video/mp4"]))
    }

    @MainActor
    func testCancelThenSendAnywayAndRetry() async throws {
        let model = Composer()
        model.port = "50123"
        model.draft.message = "See screenshot."
        model.draft.title = FeedbackTitle(text: "Original")
        model.draft.app = SelectedApp(name: "Sample")
        let id = model.draft.id
        let offline = Offline()
        await model.sendDraft(connection: offline.connection) { XCTFail() }
        XCTAssertEqual(model.sendChecks?.missing, .screenshot)
        XCTAssertNil(model.report)
        XCTAssertNil(model.destination)
        model.sendChecks = nil
        XCTAssertEqual(model.draft.id, id)
        XCTAssertEqual(model.draft.title?.text, "Original")
        XCTAssertEqual(model.draft.message, "See screenshot.")
        XCTAssertEqual(model.draft.app?.name, "Sample")
        await model.sendDraft(connection: offline.connection) { XCTFail() }
        XCTAssertEqual(model.sendChecks?.missing, .screenshot)
        await model.sendDraft(connection: offline.connection, confirmed: model.sendChecks) { XCTFail() }
        XCTAssertNil(model.sendChecks)
        XCTAssertNotNil(model.destination)
        let sent = try XCTUnwrap(model.report?.report.id)
        await model.sendDraft(connection: offline.connection) { XCTFail() }
        XCTAssertNil(model.sendChecks)
        XCTAssertEqual(model.report?.report.id, sent)
        let attempts = await offline.attempts
        XCTAssertEqual(attempts, 2)
    }
}

private actor Offline {
    var attempts = 0

    nonisolated var connection: Connection {
        Connection { _ in
            await self.count()
            throw URLError(.notConnectedToInternet)
        }
    }

    private func count() { attempts += 1 }
}
