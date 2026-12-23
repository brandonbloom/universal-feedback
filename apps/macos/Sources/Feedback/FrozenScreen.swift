import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// A window as it was when the screen froze.
struct ScreenWindow: Equatable, Sendable {
    let id: CGWindowID
    let app: String
    let pid: pid_t
    /// In points from the top left of the display.
    let frame: CGRect
}

/// Something to add to feedback: a window, an area or the whole display.
struct ScreenTarget: Equatable, Sendable {
    let display: CGDirectDisplayID
    /// The visible part, in points from the top left of the display.
    let frame: CGRect
    /// The app that owns the window.
    var app: String?
    var window: CGWindowID?
    var wholeScreen = false

    /// The same place on the live screen, for a recording.
    var live: CaptureTarget {
        if let window { return .window(window) }
        return wholeScreen ? .current(display) : .area(display, frame)
    }
}

/// One display as it looked when Quick Feedback opened. It stays in memory, and only the parts someone picks are kept.
struct FrozenScreen: @unchecked Sendable {
    let display: CGDirectDisplayID
    /// In points.
    let size: CGSize
    let image: CGImage
    /// Front to back.
    let windows: [ScreenWindow]

    private var bounds: CGRect { CGRect(origin: .zero, size: size) }

    var whole: ScreenTarget { ScreenTarget(display: display, frame: bounds, wholeScreen: true) }

    func target(_ window: ScreenWindow) -> ScreenTarget {
        ScreenTarget(display: display, frame: window.frame.intersection(bounds), app: window.app, window: window.id)
    }

    /// The window under the pointer, or the whole screen where there is none.
    func target(at point: CGPoint) -> ScreenTarget {
        windows.first { $0.frame.contains(point) }.map(target) ?? whole
    }

    /// The area between two corners, or nil while it is too small to be meant.
    func target(from start: CGPoint, to end: CGPoint) -> ScreenTarget? {
        let area = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x - start.x), height: abs(end.y - start.y)).intersection(bounds)
        guard !area.isNull, area.width >= 8, area.height >= 8 else { return nil }
        return ScreenTarget(display: display, frame: area.integral.intersection(bounds))
    }

    /// The pixels that a target covers.
    func pixels(_ frame: CGRect) -> CGRect {
        let x = CGFloat(image.width) / size.width, y = CGFloat(image.height) / size.height
        return CGRect(x: frame.minX * x, y: frame.minY * y, width: frame.width * x, height: frame.height * y)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }

    func picture(of target: ScreenTarget) throws -> Evidence {
        guard let part = image.cropping(to: pixels(target.frame)) else {
            throw Problem("Choose a visible window or area.")
        }
        return try ScreenCapture.picture(part)
    }

    /// The windows on one display, front to back, without this app’s own.
    static func windows(on display: CGRect, hidingSettings: Bool = false,
                        in list: [[String: Any]], pid: pid_t = ProcessInfo.processInfo.processIdentifier) -> [ScreenWindow] {
        list.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner != pid,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let value = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: value),
                  frame.width >= 40, frame.height >= 40, frame.intersects(display) else { return nil }
            if hidingSettings, NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == SettingsWindow.bundleID {
                return nil
            }
            return ScreenWindow(id: id, app: window[kCGWindowOwnerName as String] as? String ?? "Window", pid: owner,
                                frame: frame.offsetBy(dx: -display.minX, dy: -display.minY))
        }
    }

    /// Every display right now, at full resolution.
    @MainActor static func capture(hidingSettings: Bool = false) async throws -> [FrozenScreen] {
        let displays = try await CaptureTarget.displays(hidingSettings: hidingSettings)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] ?? []
        let captures = displays.map { id, filter in
            Task { @MainActor in
                let settings = SCStreamConfiguration()
                settings.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
                settings.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
                settings.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
                let bounds = CGDisplayBounds(id)
                return FrozenScreen(display: id, size: bounds.size, image: image,
                                    windows: windows(on: bounds, hidingSettings: hidingSettings, in: list))
            }
        }
        var screens: [FrozenScreen] = []
        for capture in captures { screens.append(try await capture.value) }
        return screens
    }
}
