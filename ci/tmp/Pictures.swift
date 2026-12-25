import XCTest
final class Pictures: XCTestCase {
    let app = XCUIApplication(); let remote = XCUIRemote.shared
    func shot(_ n: String) { sleep(2); try! XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(n).png")); print("SHOT", n) }
    func tree(_ t: String) { print("TREE \(t)\n" + app.debugDescription.split(separator: "\n").filter { $0.contains("label") || $0.contains("Keyboard") }.joined(separator: "\n")) }
    func focus(_ b: XCUIElement, _ d: XCUIRemote.Button) { for _ in 0..<5 where !b.hasFocus { remote.press(d); usleep(400000) }; print("FOCUS", b, b.exists && b.hasFocus) }
    func testPictures() {
        continueAfterFailure = true
        app.launch(); shot("1-app"); tree("app")
        focus(app.buttons["Feedback"], .up); remote.press(.select); shot("2-keyboard"); tree("keyboard")
        app.typeText("The list jumps to the top when I check off a task."); shot("3-typed"); app.typeText("\n"); shot("4-review"); tree("review")
        let add = app.buttons["Remove Screenshot"]
        focus(add, .up); if !add.hasFocus { focus(add, .right) }; shot("5-included"); remote.press(.select); shot("6-removed"); print("FOCUS removed", app.buttons["Add Screenshot"].exists); remote.press(.select); tree("included")
        focus(app.buttons["Send"], .down); remote.press(.select); shot("7-failed"); tree("failed")
        remote.press(.menu); shot("8-closed")
        focus(app.buttons["Feedback"], .up); remote.press(.select); shot("9-kept")
        FileManager.default.createFile(atPath: "/tmp/start-sink", contents: nil); sleep(4)
        focus(app.buttons["Retry"], .down); remote.press(.select); usleep(1500000)
        try! XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/10-sent.png")); tree("sent"); sleep(4); shot("11-after")
        focus(app.buttons["Feedback"], .up); remote.press(.select); shot("12-new"); remote.press(.menu); shot("13-menu"); remote.press(.menu); shot("14-menu2")
    }
}
