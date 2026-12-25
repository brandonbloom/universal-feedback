import Foundation
import XCTest
@testable import UFBTV

final class DraftTests: XCTestCase {
    private let picture = Data([1, 2, 3])

    func testRetryingSendsTheIdenticalReportUntilSomethingChanges() throws {
        var draft = Draft(fields: ["app": "Little List"], screenshot: picture)
        draft.message = "Stuck"
        let first = try draft.report().id
        draft.message = "Stuck"
        XCTAssertEqual(try draft.report().id, first)
        draft.message = "Stuck again"
        let second = try draft.report().id
        XCTAssertNotEqual(second, first)
        draft.include(true)
        XCTAssertNotEqual(try draft.report().id, second)
    }

    func testASuggestedPictureIsLeftOutUntilChosen() throws {
        var draft = Draft(screenshot: picture)
        XCTAssertFalse(draft.isReady)
        draft.message = " Hello "
        XCTAssertEqual(try draft.report().message, "Hello")
        XCTAssertTrue(try draft.report().files.isEmpty)
        draft.include(true)
        XCTAssertEqual(Array(try draft.report().files.keys), ["attachments/Screenshot.jpg"])
    }

    func testAPictureIsEnoughAndAMissingOneIsNeverIncluded() {
        XCTAssertTrue(Draft(screenshot: picture, includesScreenshot: true).isReady)
        var none = Draft(includesScreenshot: true)
        none.include(true)
        XCTAssertFalse(none.includesScreenshot)
        XCTAssertFalse(none.isReady)
    }

    func testClosingDropsADraftThatOnlyHasThePictureItStartedWith() throws {
        var draft = Draft(screenshot: picture, includesScreenshot: true)
        XCTAssertFalse(draft.isWorthKeeping)
        _ = try draft.report()
        XCTAssertTrue(draft.isWorthKeeping)
        draft.include(false)
        XCTAssertFalse(draft.isWorthKeeping)
        draft.message = "Stuck"
        XCTAssertTrue(draft.isWorthKeeping)
        var chosen = Draft(screenshot: picture)
        chosen.include(true)
        XCTAssertTrue(chosen.isWorthKeeping)
    }
}
