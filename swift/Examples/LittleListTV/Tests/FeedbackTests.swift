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

    func testDetailsListWhatGoesAlong() {
        openFeedback()
        app.typeText("The list jumps to the top.\n")
        let details = app.buttons["Details"]
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        for _ in 0..<4 where !details.hasFocus { remote.press(.up) }
        XCTAssertTrue(details.hasFocus)
        remote.press(.select)
        let alert = app.alerts["Details"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.element(matching: NSPredicate(format: "label BEGINSWITH 'App: '")).exists)
        remote.press(.menu)
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Send"].exists)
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
