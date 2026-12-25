import XCTest

final class Screens: XCTestCase {
    let long = "The kitchen list. It has 140 items, and the page stops at about 50. I scrolled down twice and waited."

    func type(_ screen: String, _ try: Int) {
        let app = XCUIApplication()
        app.launchArguments = ["-UFBSamples", "YES", "-UFBSampleScreen", screen]
        app.launch(); sleep(5)
        let box = app.textViews.firstMatch
        guard box.waitForExistence(timeout: 10) else { return print("TYPED \(screen) no box") }
        box.tap(); sleep(1)
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap(); sleep(1) }
        app.typeText(long)
        for _ in 0..<8 where (box.value as? String)?.count != long.count { sleep(2) }
        let value = box.value as? String ?? ""
        print("TYPED \(screen) \(value == long ? "same" : "DIFFERENT") [\(value)] log=\(box.identifier)")
    }

    func testTyping() {
        continueAfterFailure = true
        for n in 1...2 { type("asked", n) }
    }
}
