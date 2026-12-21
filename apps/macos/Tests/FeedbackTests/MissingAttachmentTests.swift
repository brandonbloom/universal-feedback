import XCTest
import UFB
@testable import Feedback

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
        model.draft.app = "Sample"
        let id = model.draft.id
        let transport = Offline()
        await model.sendDraft(transport: transport) { XCTFail() }
        XCTAssertEqual(model.missingAttachment, .screenshot)
        XCTAssertNil(model.report)
        XCTAssertNil(model.destination)
        model.missingAttachment = nil
        XCTAssertEqual(model.draft.id, id)
        XCTAssertEqual(model.draft.title?.text, "Original")
        XCTAssertEqual(model.draft.message, "See screenshot.")
        XCTAssertEqual(model.draft.app, "Sample")
        await model.sendDraft(transport: transport) { XCTFail() }
        XCTAssertEqual(model.missingAttachment, .screenshot)
        await model.sendDraft(transport: transport, sendAnyway: true) { XCTFail() }
        XCTAssertNil(model.missingAttachment)
        XCTAssertNotNil(model.destination)
        let sent = try XCTUnwrap(model.report?.manifest.id)
        await model.sendDraft(transport: transport) { XCTFail() }
        XCTAssertNil(model.missingAttachment)
        XCTAssertEqual(model.report?.manifest.id, sent)
        let attempts = await transport.attempts
        XCTAssertEqual(attempts, 2)
    }
}

private actor Offline: Transport {
    var attempts = 0
    func perform(_ request: URLRequest) async throws -> Data {
        attempts += 1
        throw URLError(.notConnectedToInternet)
    }
}
