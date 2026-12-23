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
enum SettingsWindow {
    nonisolated static let bundleID = "com.apple.systempreferences"

    static var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    static var isFrontmost: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID }

    /// The largest System Settings window on screen.
    static func find() -> CGWindowID? {
        let owners = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
        guard !owners.isEmpty,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        return windows.compactMap { window -> (id: CGWindowID, area: CGFloat)? in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owners.contains(owner),
                  window[kCGWindowLayer as String] as? Int == 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = bounds(window), bounds.width > 400, bounds.height > 240 else { return nil }
            return (id, bounds.width * bounds.height)
        }.max { $0.area < $1.area }?.id
    }

    /// Whether a prompt is open over the window, such as the one for Touch ID.
    /// System Settings stays frontmost, so go by the prompt's place: in front,
    /// smaller, and centered like a sheet.
    static func isCovered(
        _ id: CGWindowID,
        in windows: [[String: Any]] = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                                 kCGNullWindowID) as? [[String: Any]] ?? [],
        pid: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        // The list runs from front to back.
        guard let index = windows.firstIndex(where: { $0[kCGWindowNumber as String] as? CGWindowID == id }),
              let settings = bounds(windows[index]) else { return false }
        return windows[..<index].contains { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t != pid,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0, let prompt = bounds(window) else { return false }
            return prompt.width > 150 && prompt.height > 100 && prompt.width < settings.width
                && abs(prompt.midX - settings.midX) < 4 && prompt.intersects(settings)
        }
    }

    /// Asks about one window, which is quicker than listing them all. The
    /// window server measures from the top of the primary display.
    static func bounds(of id: CGWindowID) -> CGRect? {
        var value = UnsafeRawPointer(bitPattern: UInt(id))
        guard let ids = CFArrayCreate(nil, &value, 1, nil),
              let window = (CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]])?.first,
              window[kCGWindowIsOnscreen as String] as? Bool == true else { return nil }
        return bounds(window)
    }

    private static func bounds(_ window: [String: Any]) -> CGRect? {
        (window[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
    }
}

/// Looks up the window away from the main thread. A lookup is usually quick,
/// but a slow one would otherwise freeze the panel mid-motion.
final class SettingsTracker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "SettingsTracker", qos: .userInteractive)
    private let lock = NSLock()
    private var bounds: CGRect?
    private var covered = false
    private var busy = false
    // Only used on the queue.
    private var window: CGWindowID?
    private var lookups = 0

    /// Returns the latest known bounds, and whether a prompt covers the window,
    /// and starts the next lookup.
    func next() -> (bounds: CGRect?, covered: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if !busy {
            busy = true
            queue.async { self.look() }
        }
        return (bounds, covered)
    }

    private func look() {
        // Someone can close the window and open another.
        if window == nil || lookups % 30 == 0 { window = SettingsWindow.find() }
        // Listing every window is slower, so check for a prompt less often.
        let prompt = lookups % 6 == 0 ? window.map { SettingsWindow.isCovered($0) } ?? false : nil
        lookups += 1
        let found = window.flatMap { SettingsWindow.bounds(of: $0) }
        if found == nil { window = nil }
        lock.lock()
        bounds = found
        if let prompt { covered = prompt }
        busy = false
        lock.unlock()
    }
}
