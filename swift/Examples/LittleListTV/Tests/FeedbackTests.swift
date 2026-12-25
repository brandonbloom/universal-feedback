import XCTest

/// Drives the sample with a remote. Nothing needs to be listening: a failed send keeps the draft.
final class FeedbackTests: XCTestCase {
    private let app = XCUIApplication()
    private let remote = XCUIRemote.shared

    override func setUp() {
        continueAfterFailure = false
        app.launch()
    }

    func testClosingAndFailingKeepTheDraft() {
        openFeedback()
        app.typeText("The list jumps to the top.\n")
        let message = app.buttons["The list jumps to the top."]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Send"].hasFocus)

        remote.press(.menu)
        XCTAssertTrue(app.buttons["Feedback"].waitForExistence(timeout: 5))
        openFeedback(typing: false)
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Send"].hasFocus)

        for _ in 0..<3 where !message.hasFocus { remote.press(.up); if !message.hasFocus { remote.press(.left) } }
        XCTAssertTrue(message.hasFocus)
        remote.press(.down)
        XCTAssertTrue(app.buttons["Send"].hasFocus)
    }

    private func openFeedback(typing: Bool = true) {
        let button = app.buttons["Feedback"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        for _ in 0..<6 where !button.hasFocus { remote.press(.up) }
        XCTAssertTrue(button.hasFocus)
        remote.press(.select)
        if typing { XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10)) }
    }
}
