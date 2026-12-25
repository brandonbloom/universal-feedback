import XCTest

/// Drives the sample. Nothing needs to be listening: a failed send keeps the draft.
@MainActor final class FeedbackTests: XCTestCase {
    private let app = XCUIApplication()
    private let words = "The list jumps to the top."

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
    }

    func testClosingAndFailingKeepTheDraft() {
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
