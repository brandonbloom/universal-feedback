import XCTest

final class Tour: XCTestCase {
    func testTour() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-UFBSamples", "YES"]
        app.launch()
        sleep(2)
        tap(app.buttons["New Feedback"].firstMatch); sleep(1)
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap(); sleep(1) }
        shot("tour-1-new")
        app.typeText("The search results disappear when I go back.")
        sleep(1)
        let field = app.textFields.firstMatch
        field.tap(); sleep(1); shot("tour-2-to")
        app.typeText("sam"); sleep(1); shot("tour-3-typing")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'sam@example.org'")).firstMatch); sleep(1); shot("tour-4-email")
        tap(app.buttons["Signature"].firstMatch); sleep(1); shot("tour-5-signature")
        tap(app.buttons["Signature Settings…"].firstMatch); sleep(1); shot("tour-6-settings")
        tap(app.buttons["Done"].firstMatch); sleep(1)
        tap(app.buttons["More options"].firstMatch); sleep(1); shot("tour-7-more")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap(); sleep(1)
        tap(app.buttons["Next"].firstMatch); usleep(700_000); shot("tour-8-sent"); sleep(1); shot("tour-8b-sent")
        sleep(4); shot("tour-9-list")
        let row = app.staticTexts["Collection page won’t load"].firstMatch
        tap(row); sleep(1); shot("tour-10-unconfirmed")
        tap(app.buttons["Retry"].firstMatch); usleep(500_000); shot("tour-11-retrying"); sleep(6)
        app.staticTexts["Checkout button hidden"].firstMatch.swipeLeft(); sleep(1); shot("tour-12-swipe")
    }

    func tap(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 4), element.isHittable { element.tap() } else { print("MISSING \(element)") }
    }
}
