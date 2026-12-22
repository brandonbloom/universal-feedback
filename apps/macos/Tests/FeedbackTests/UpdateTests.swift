import XCTest
@testable import Feedback

final class UpdateTests: XCTestCase {
    func testUpdateWaitsForAPauseBetweenReports() {
        var quiet = QuietPeriod()
        let start = Date()
        XCTAssertFalse(quiet.check(idle: true, now: start))
        XCTAssertFalse(quiet.check(idle: true, now: start + 29))
        XCTAssertFalse(quiet.check(idle: false, now: start + 31))
        XCTAssertFalse(quiet.check(idle: true, now: start + 40))
        XCTAssertTrue(quiet.check(idle: true, now: start + 70))
    }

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
