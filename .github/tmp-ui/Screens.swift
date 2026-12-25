import XCTest

func shot(_ name: String) {
    let picture = XCUIScreen.main.screenshot().image
    let size = CGSize(width: picture.size.width * 2, height: picture.size.height * 2)
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
        picture.draw(in: CGRect(origin: .zero, size: size))
    }
    print("\nBEGIN \(name).jpg\n" + data.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed]) + "\nEND \(name).jpg")
}

final class Screens: XCTestCase {
    func open(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UFBSamples", "YES", "-UFBSampleScreen", screen]
        app.launch()
        sleep(5)
        return app
    }
    func tap(_ element: XCUIElement) {
        if element.waitForExistence(timeout: 5), element.isHittable { element.tap() } else { print("MISSING \(element)") }
    }

    func testScreens() {
        continueAfterFailure = true
        for look in ["light", "dark"] {
            XCUIDevice.shared.appearance = look == "dark" ? .dark : .light
            _ = open("sent"); shot("sent-\(look)")
            let asked = open("asked"); shot("asked-\(look)")
            if look == "dark" { continue }
            tap(asked.textViews.firstMatch); sleep(1)
            if asked.buttons["Continue"].exists { asked.buttons["Continue"].tap(); sleep(1) }
            asked.typeText("The kitchen list. It has 140 items, and the page stops at about 50."); sleep(1)
            shot("asked-typing")
            tap(asked.buttons["Send"].firstMatch); sleep(4)
            shot("asked-sent")
            tap(asked.buttons["More options"].firstMatch); sleep(1); shot("asked-menu")
            tap(asked.buttons["Details"].firstMatch); sleep(2); shot("asked-details")
            let draft = open("draft")
            tap(draft.buttons["More options"].firstMatch); sleep(1); shot("draft-menu")
            tap(draft.buttons["Delete Draft"].firstMatch); sleep(1); shot("draft-delete")
        }
        let app = XCUIApplication()
        XCUIDevice.shared.appearance = .light
        app.launchArguments = ["-UFBSamples", "YES"]
        app.launch(); sleep(4)
        tap(app.buttons["New Feedback"].firstMatch); sleep(2)
        app.typeText("The page jumps when I rotate the phone."); sleep(1)
        shot("close-1-typing")
        tap(app.buttons["Close"].firstMatch); sleep(2); shot("close-2-list")
    }
}
