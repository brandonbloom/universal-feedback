import AppKit
import XCTest
@testable import Feedback

final class AccessGuideTests: XCTestCase {
    private func window(_ pid: Int32, layer: Int = 0, name: String? = nil) -> [String: Any] {
        var window: [String: Any] = [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer]
        window[kCGWindowName as String] = name
        return window
    }

    func testOtherAppsWindowTitlesRevealAccess() {
        XCTAssertNil(ScreenAccess.windowTitlesVisible(in: [], pid: 1))
        XCTAssertNil(ScreenAccess.windowTitlesVisible(in: [window(1, name: "Mine"), window(2, layer: 25, name: "Menubar")], pid: 1))
        XCTAssertEqual(ScreenAccess.windowTitlesVisible(in: [window(1, name: "Mine"), window(2)], pid: 1), false)
        XCTAssertEqual(ScreenAccess.windowTitlesVisible(in: [window(2), window(3, name: "Notes")], pid: 1), true)
    }

    func testRequestIsRememberedForTheReopenedApp() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let now = Date()
        XCTAssertFalse(ScreenAccess.requestedRecently(now: now, in: defaults))
        ScreenAccess.rememberRequest(at: now, in: defaults)
        XCTAssertTrue(ScreenAccess.requestedRecently(now: now + 60, in: defaults))
        XCTAssertFalse(ScreenAccess.requestedRecently(now: now + 3600, in: defaults))
        ScreenAccess.forgetRequest(in: defaults)
        XCTAssertFalse(ScreenAccess.requestedRecently(now: now, in: defaults))
    }

    func testGuideDocksInsideSettingsAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let settings = CGRect(x: 400, y: 200, width: 715, height: 600)
        let dock = GuideLayout.dock(in: settings, visible: screen)
        XCTAssertTrue(settings.contains(dock))
        XCTAssertEqual(dock.maxX, settings.maxX - 8)
        for height in [CGFloat(600), 800] {
            let window = CGRect(x: 400, y: 100, width: 715, height: height)
            XCTAssertEqual(window.maxY - GuideLayout.dock(in: window, visible: screen).maxY, 436)
        }
        let short = CGRect(x: 400, y: 100, width: 715, height: 500)
        XCTAssertEqual(GuideLayout.dock(in: short, visible: screen).minY, short.minY + 8)
        XCTAssertTrue(screen.contains(GuideLayout.dock(in: settings.offsetBy(dx: 700, dy: -400), visible: screen)))
        XCTAssertTrue(screen.contains(GuideLayout.dock(in: settings.offsetBy(dx: -700, dy: 0), visible: screen)))
    }

    func testPromptOverSettingsIsNoticed() {
        func window(_ id: CGWindowID, pid: Int32, _ frame: CGRect) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid,
             kCGWindowBounds as String: frame.dictionaryRepresentation]
        }
        let settings = window(1, pid: 10, CGRect(x: 100, y: 100, width: 740, height: 800))
        let prompt = window(2, pid: 20, CGRect(x: 340, y: 400, width: 260, height: 300))
        XCTAssertTrue(SettingsWindow.isCovered(1, in: [prompt, settings], pid: 30))
        XCTAssertFalse(SettingsWindow.isCovered(1, in: [settings, prompt], pid: 30), "Behind the window")
        XCTAssertFalse(SettingsWindow.isCovered(1, in: [prompt, settings], pid: 20), "The guide itself")
        let pane = window(3, pid: 20, CGRect(x: 319, y: 100, width: 521, height: 800))
        let screen = window(4, pid: 20, CGRect(x: 0, y: 0, width: 1512, height: 982))
        XCTAssertFalse(SettingsWindow.isCovered(1, in: [pane, screen, settings], pid: 30))
        XCTAssertFalse(SettingsWindow.isCovered(1, in: [], pid: 30))
    }

    func testGuideFliesFromTheButtonToTheDock() {
        let button = CGRect(x: 100, y: 700, width: 60, height: 24), dock = CGRect(x: 600, y: 200, width: 520, height: 104)
        XCTAssertEqual(GuideLayout.progress(after: 0), 0)
        XCTAssertEqual(GuideLayout.progress(after: GuideLayout.flight), 1)
        XCTAssertLessThan(GuideLayout.progress(after: 0.1), GuideLayout.progress(after: 0.2))
        XCTAssertEqual(GuideLayout.center(from: button, to: dock, progress: 0), CGPoint(x: button.midX, y: button.midY))
        XCTAssertEqual(GuideLayout.center(from: button, to: dock, progress: 1), CGPoint(x: dock.midX, y: dock.midY))
    }

    func testGuideFollowsSmoothlyAtAnyFrameRate() {
        let start = CGRect(x: 0, y: 0, width: 520, height: 104), end = start.offsetBy(dx: 300, dy: -200)
        var fast = GuideFollower(start), slow = GuideFollower(start)
        for _ in 0..<12 { fast.follow(end, for: 1 / 120) }
        for _ in 0..<6 { slow.follow(end, for: 1 / 60) }
        XCTAssertEqual(fast.frame.minX, slow.frame.minX, accuracy: 0.01)
        XCTAssertGreaterThan(fast.frame.minX, 0)
        XCTAssertLessThan(fast.frame.minX, 300)
        for _ in 0..<120 { fast.follow(end, for: 1 / 120) }
        XCTAssertEqual(fast.frame, end)
    }
}
