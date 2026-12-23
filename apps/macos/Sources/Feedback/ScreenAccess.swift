import AppKit

/// Screen Recording access, as macOS sees it right now.
enum ScreenAccess {
    static let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    static var granted: Bool { CGPreflightScreenCaptureAccess() || windowTitlesVisible() == true }

    /// Access is on, but this process started without it and can't capture yet.
    static var needsRelaunch: Bool { granted && !CGPreflightScreenCaptureAccess() }

    /// The preflight answer can stay false until the app restarts. macOS also
    /// hides other apps' window titles without access, and that updates live.
    /// Returns nil when no other app has a window to judge by.
    static func windowTitlesVisible(
        in windows: [[String: Any]] = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                                 kCGNullWindowID) as? [[String: Any]] ?? [],
        pid: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Bool? {
        let others = windows.filter {
            $0[kCGWindowLayer as String] as? Int == 0 && $0[kCGWindowOwnerPID as String] as? pid_t != pid
        }
        guard !others.isEmpty else { return nil }
        return others.contains { !($0[kCGWindowName as String] as? String ?? "").isEmpty }
    }

    /// An entry left by a differently signed build looks switched on but does
    /// nothing. Clear only this app's entry, so the list starts without it.
    static func clearStaleEntry() async {
        guard Bundle.main.bundleURL.pathExtension == "app", let id = Bundle.main.bundleIdentifier,
              !CGPreflightScreenCaptureAccess(), windowTitlesVisible() == false else { return }
        await clearEntry(id)
    }

    private static func clearEntry(_ id: String) async {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "ScreenCapture", id]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            process.waitUntilExit()
        }.value
    }

    // macOS may offer to quit and reopen the app as soon as access is on.
    // Remember the request so the next launch can return to the draft.
    private static let requestKey = "screenAccessRequested"

    static func rememberRequest(at date: Date = Date(), in defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: requestKey)
    }

    static func forgetRequest(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: requestKey)
        defaults.removeObject(forKey: quickKey)
    }

    // Which form asked, so the next launch returns to the same one.
    private static let quickKey = "screenAccessFromQuickFeedback"

    /// - Parameter new: Nothing was written yet, so the saved draft is not the one to return to.
    static func returnToQuickFeedback(new: Bool, in defaults: UserDefaults = .standard) { defaults.set(new, forKey: quickKey) }

    /// Nil if the full form asked.
    static func returnsToNewQuickFeedback(in defaults: UserDefaults = .standard) -> Bool? {
        defaults.object(forKey: quickKey) as? Bool
    }

    static func requestedRecently(now: Date = Date(), in defaults: UserDefaults = .standard) -> Bool {
        guard let date = defaults.object(forKey: requestKey) as? Date else { return false }
        return (0..<600).contains(now.timeIntervalSince(date))
    }
}

#if DEBUG
extension ScreenAccess {
    private static let replayKey = "screenAccessReplay"

    /// Takes this app's access away and marks the next launch to ask for it again.
    static func startReplay() async {
        guard Bundle.main.bundleURL.pathExtension == "app", let id = Bundle.main.bundleIdentifier else { return }
        await clearEntry(id)
        UserDefaults.standard.set(true, forKey: replayKey)
    }

    static func takeReplay(in defaults: UserDefaults = .standard) -> Bool {
        defer { defaults.removeObject(forKey: replayKey) }
        return defaults.bool(forKey: replayKey)
    }
}
#endif

/// Finds the System Settings window. Window bounds need no permission.
@MainActor
enum SettingsWindow {
    nonisolated static let bundleID = "com.apple.systempreferences"

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    static var isFrontmost: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID }

    static func frame() -> CGRect? {
        let owners = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        guard !owners.isEmpty, let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        let frames = windows.compactMap { window -> CGRect? in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owners.contains(owner),
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 400, frame.height > 240
            else { return nil }
            return frame
        }
        // The window server measures from the top of the primary display.
        return frames.max { $0.width * $0.height < $1.width * $1.height }.map {
            CGRect(x: $0.minX, y: primary.frame.height - $0.maxY, width: $0.width, height: $0.height)
        }
    }
}
