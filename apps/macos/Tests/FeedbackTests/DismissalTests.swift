import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class DismissalTests: XCTestCase {
    @MainActor
    func testSendFromDraft() async {
        let model = Composer()
        model.port = "50123"
        model.titles = TitleSuggestions { _ in "Direct send" }
        var submission: Report?
        model.didSend = { reviewed, _ in submission = reviewed.report }
        var closed = false
        await model.sendDraft(connection: .working) { closed = true }
        XCTAssertFalse(closed)
        XCTAssertNil(model.report)
        model.draft.message = "A direct send"
        await model.sendDraft(connection: .working) { closed = true }
        XCTAssertTrue(closed)
        XCTAssertEqual(submission?.fields["subject"], "Direct send")
        XCTAssertEqual(model.draft.message, "")
    }

    @MainActor
    func testOnlyConfirmedAndApprovedDeliveryClosesAndResets() async throws {
        let model = Composer()
        model.port = "50123"
        let url = try XCTUnwrap(LocalReceiver.endpoint(port: model.port))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("approved")
        try Data().write(to: marker)
        model.approval = try XCTUnwrap(Approval(arguments: [
            "UFBPort": model.port, "UFBApprovalDirectory": marker.path
        ]))
        model.draft.message = "Example"
        model.draft.app = SelectedApp(name: "Sample")
        model.review()
        let report = try XCTUnwrap(model.report)
        var closures = 0
        func submit(fail: Bool) async {
            await model.sendReviewed(report, to: url, connection: fail ? .offline : .working) {
                closures += 1
            }
        }
        await submit(fail: true)
        XCTAssertEqual(closures, 0)
        XCTAssertNil(model.receipt)
        await submit(fail: false)
        XCTAssertEqual(closures, 0)
        XCTAssertEqual(model.receipt?.ref, "#1")
        XCTAssertEqual(model.report?.report.id, report.report.id)
        XCTAssertEqual(model.draft.message, "Example")
        try FileManager.default.removeItem(at: marker)
        await submit(fail: false)
        XCTAssertEqual(closures, 1)
        XCTAssertNil(model.receipt)
        XCTAssertNil(model.report)
        XCTAssertNil(model.destination)
        XCTAssertNil(model.draft.app)
        XCTAssertEqual(model.draft.message, "")
        XCTAssertNotEqual(model.draft.id, report.report.id)
        XCTAssertTrue(model.approvesMessage)
        await submit(fail: false)
        XCTAssertEqual(closures, 1)
    }
}
