import AppKit
import XCTest
@testable import Feedback

// Use a real, offscreen AppKit window. Intercept every operation that could
// activate the test runner or put a window on the user's desktop.
@MainActor
private final class PresentationWindow: NSWindow {
    var events: [String] = []
    var minimized = false
    override var isMiniaturized: Bool { minimized }
    override func deminiaturize(_ sender: Any?) {
        minimized = false
        events.append("restore")
    }
    override func makeKeyAndOrderFront(_ sender: Any?) { events.append("key") }
    override func orderFrontRegardless() { events.append("front") }
}

final class WindowPresentationTests: XCTestCase {
    @MainActor
    func testFeedbackWindowsKeepAppInSwitcherUntilLastClose() {
        _ = NSApplication.shared
        func fixture() -> PresentationWindow {
            PresentationWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
        }
        var windows = FeedbackWindows()
        XCTAssertEqual(windows.policy, .accessory)
        let draft = fixture()
        let history = fixture()
        windows.show(draft)
        windows.show(draft)
        XCTAssertEqual(windows.policy, .regular)
        windows.show(history)
        windows.close(draft)
        XCTAssertEqual(windows.policy, .regular)
        windows.close(history)
        XCTAssertEqual(windows.policy, .accessory)
    }

    @MainActor
    func testMenuHandoffAndReopening() async {
        _ = NSApplication.shared
        let window = PresentationWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                                        styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let behavior = window.collectionBehavior
        window.minimized = true
        window.presentFeedbackWindow {
            window.events.append("activate")
            return false
        }
        XCTAssertTrue(window.events.isEmpty)
        XCTAssertEqual(window.collectionBehavior, behavior.union(.moveToActiveSpace))
        await nextDefaultTurn()
        XCTAssertEqual(window.events, ["restore", "activate", "key", "front"])
        XCTAssertEqual(window.level, .normal)

        window.events.removeAll()
        window.presentFeedbackWindow {
            window.events.append("activate")
            return true
        }
        await nextDefaultTurn()
        XCTAssertEqual(window.events, ["activate", "key"])
        XCTAssertEqual(window.level, .normal)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor
    private func nextDefaultTurn() async {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform(inModes: [.default]) { continuation.resume() }
        }
    }
}
