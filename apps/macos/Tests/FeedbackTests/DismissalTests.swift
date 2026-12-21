import XCTest
import UFB
@testable import Feedback

final class DismissalTests: XCTestCase {
    @MainActor
    func testSendFromDraft() async {
        let model = Composer()
        model.port = "50123"
        model.titles = TitleSuggestions { _ in "Direct send" }
        var submission: Manifest?
        model.didSend = { submission = $0 }
        var closed = false
        await model.sendDraft(transport: TestReceiver(fail: false)) { closed = true }
        XCTAssertFalse(closed)
        XCTAssertNil(model.report)
        model.draft.message = "A direct send"
        await model.sendDraft(transport: TestReceiver(fail: false)) { closed = true }
        XCTAssertTrue(closed)
        XCTAssertEqual(submission?.subject, "Direct send")
        XCTAssertEqual(submission?.subjectSource, "generated")
        XCTAssertEqual(model.draft.message, "")
    }

    @MainActor
    func testOnlyConfirmedAndApprovedDeliveryClosesAndResets() async throws {
        let model = Composer()
        model.port = "50123"
        let url = try XCTUnwrap(LocalTransport.endpoint(port: model.port))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("approved")
        try Data().write(to: marker)
        model.approval = try XCTUnwrap(Approval(arguments: [
            "UFBPort": model.port, "UFBApprovalDirectory": marker.path
        ]))
        model.draft.message = "Example"
        model.draft.app = "Sample"
        model.review()
        let report = try XCTUnwrap(model.report)
        var closures = 0
        func submit(fail: Bool) async {
            await model.sendReviewed(report, to: url, transport: TestReceiver(fail: fail)) {
                closures += 1
            }
        }
        await submit(fail: true)
        XCTAssertEqual(closures, 0)
        XCTAssertNil(model.receipt)
        await submit(fail: false)
        XCTAssertEqual(closures, 0)
        XCTAssertEqual(model.receipt?.id, report.manifest.id)
        XCTAssertEqual(model.report?.manifest.id, report.manifest.id)
        XCTAssertEqual(model.draft.message, "Example")
        try FileManager.default.removeItem(at: marker)
        await submit(fail: false)
        XCTAssertEqual(closures, 1)
        XCTAssertNil(model.receipt)
        XCTAssertNil(model.report)
        XCTAssertNil(model.destination)
        XCTAssertNil(model.draft.app)
        XCTAssertEqual(model.draft.message, "")
        XCTAssertNotEqual(model.draft.id, report.manifest.id)
        XCTAssertTrue(model.approvesMessage)
        await submit(fail: false)
        XCTAssertEqual(closures, 1)
    }
}

private struct TestReceiver: Transport {
    let fail: Bool

    func perform(_ request: URLRequest) async throws -> Data {
        if fail { throw URLError(.notConnectedToInternet) }
        if request.httpMethod == "POST" {
            let manifest = try JSONDecoder().decode(Manifest.self, from: XCTUnwrap(request.httpBody))
            return try JSONSerialization.data(withJSONObject: ["id": manifest.id.uuidString, "received": "now"])
        }
        return try JSONSerialization.data(withJSONObject: [
            "ufb": Wire.version, "maxBytes": 1024, "chunkBytes": 1024, "features": []
        ])
    }
}
