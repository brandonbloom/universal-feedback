import XCTest

final class Screens: XCTestCase {
    let long = "The kitchen list. It has 140 items, and the page stops at about 50. I scrolled down twice and waited, but nothing more came in. Then I closed it and tried again."

    func type(_ screen: String, _ try: Int) {
        let app = XCUIApplication()
        app.launchArguments = ["-UFBSamples", "YES", "-UFBSampleScreen", screen]
        app.launch(); sleep(5)
        let box = app.textViews.firstMatch
        guard box.waitForExistence(timeout: 10) else { return print("TYPED \(screen) no box") }
        box.tap(); sleep(1)
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap(); sleep(1) }
        app.typeText(long); sleep(1)
        let value = box.value as? String ?? ""
        print("TYPED \(screen) \(value == long ? "same" : "DIFFERENT") [\(value)] log=\(box.identifier)")
    }

    func testTyping() {
        continueAfterFailure = true
        for n in 1...3 { type("asked", n); type("new", n) }
    }
}
