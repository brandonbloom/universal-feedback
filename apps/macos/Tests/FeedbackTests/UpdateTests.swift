import XCTest
@testable import Feedback

final class UpdateTests: XCTestCase {
    @MainActor
    func testUpdateWaitsForDraftAndTransfers() async {
        let model = Composer()
        XCTAssertTrue(model.canRestartForUpdate)
        model.busy = true
        XCTAssertFalse(model.canRestartForUpdate)
        model.busy = false
        model.draft.message = "Unsent"
        XCTAssertFalse(model.canRestartForUpdate)
        model.review()
        XCTAssertFalse(model.canRestartForUpdate)
        model.reset()
        XCTAssertTrue(model.canRestartForUpdate)
    }
}
