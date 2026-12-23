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
    func testScreens() {
        for look in ["light", "dark"] {
            XCUIDevice.shared.appearance = look == "dark" ? .dark : .light
            for screen in ["list", "new", "draft", "email", "github", "account", "asks", "security", "unconfirmed", "sent", "share"] {
                let app = XCUIApplication()
                app.launchArguments = ["-UFBSamples", "YES", "-UFBSampleScreen", screen]
                app.launch()
                sleep(3)
                shot("\(screen)-\(look)")
            }
        }
    }
}
