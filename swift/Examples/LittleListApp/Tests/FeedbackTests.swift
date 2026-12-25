import XCTest

/// Drives the sample. One test needs nothing listening, because a failed send keeps the draft.
/// The other needs `ufb sink` and `TEST_RUNNER_UFB_SINK=1`.
@MainActor final class FeedbackTests: XCTestCase {
    private let app = XCUIApplication()
    private let words = "The list jumps to the top."

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
    }

    private let listening = ProcessInfo.processInfo.environment["UFB_SINK"] != nil

    func testClosingAndFailingKeepTheDraft() throws {
        try XCTSkipIf(listening)
        openFeedback()
        picture("1 New form")
        app.typeText(words)
        app.buttons["Add screenshot"].press()
        XCTAssertTrue(app.buttons["Preview Screenshot.png"].waitForExistence(timeout: 5))
        picture("2 Draft with the screenshot")
        app.buttons["Close"].firstMatch.press()

        openFeedback()
        XCTAssertTrue(app.buttons["Preview Screenshot.png"].waitForExistence(timeout: 5))
        XCTAssertTrue(message.exists)
        app.buttons["Send"].firstMatch.press()
        XCTAssertTrue(app.buttons["Retry"].firstMatch.waitForExistence(timeout: 20))
        picture("3 Nothing was listening")
    }

    func testSendingAsksAboutAPassword() throws {
        try XCTSkipUnless(listening)
        openFeedback()
        app.typeText("The password: sunflower-42 stopped working.")
        app.buttons["Send"].firstMatch.press()
        XCTAssertTrue(app.buttons["Back to Draft"].firstMatch.waitForExistence(timeout: 10))
        picture("4 Question at Send")
        // The question covers the form, so its button is the one that can be pressed.
        app.buttons.matching(identifier: "Send").allElementsBoundByIndex.last { $0.isHittable }?.press()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label ENDSWITH ' sent' OR value ENDSWITH ' sent'")).firstMatch
            .waitForExistence(timeout: 20))
        picture("5 Sent")
    }

    private var message: XCUIElement {
        app.textViews.containing(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
    }

    private func openFeedback() {
        let button = app.buttons["Feedback"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        button.press()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 10))
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}

private extension XCUIElement {
    func press() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}
