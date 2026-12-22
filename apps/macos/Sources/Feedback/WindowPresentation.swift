import AppKit

// Track only our two top-level windows. Sheets, status items and invisible
// AppKit implementation windows should never keep the Dock icon alive.
struct FeedbackWindows {
    private var open = Set<ObjectIdentifier>()

    var policy: NSApplication.ActivationPolicy { open.isEmpty ? .accessory : .regular }

    mutating func show(_ window: NSWindow) { open.insert(ObjectIdentifier(window)) }
    mutating func close(_ window: NSWindow) { open.remove(ObjectIdentifier(window)) }
}

@MainActor
enum FeedbackAppPolicy {
    private static var windows = FeedbackWindows()

    /// True while the composer or a sent report is open, even if minimized or hidden.
    static var hasOpenWindow: Bool { windows.policy == .regular }

    static func show(_ window: NSWindow) {
        windows.show(window)
        apply()
    }

    static func close(_ window: NSWindow) {
        windows.close(window)
        apply()
    }

    private static func apply() {
        if NSApp.activationPolicy() != windows.policy {
            NSApp.setActivationPolicy(windows.policy)
        }
    }
}

extension NSWindow {
    private func activateFeedbackApp() {
        FeedbackAppPolicy.show(self)
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        NSApp.activate()
    }

    // Open is an explicit request for keyboard input. Request activation while
    // handling the menu action, then target this window once tracking ends.
    func presentHistoryWindow() {
        activateFeedbackApp()
        presentFeedbackWindow { [weak self] in
            guard let self else { return false }
            self.orderFront(nil)
            if !NSApp.isActive { NSApp.activate() }
            // Activation and ordering can complete on different turns.
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isVisible, NSApp.isActive, !self.isKeyWindow,
                          self.attachedSheet == nil, !self.isMiniaturized else { return }
                    self.makeKey()
                }
            }
            return NSApp.isActive
        }
    }

    // Let the status menu finish tracking before requesting keyboard focus.
    // RunLoop's default mode excludes the nested event-tracking loop.
    func presentFeedbackWindow() {
        presentFeedbackWindow { [weak self] in
            self?.activateFeedbackApp()
            return NSApp.isActive
        }
    }

    func presentFeedbackWindow(activate: @escaping @MainActor () -> Bool) {
        // Follow the invoking Space without placing the window on every desktop.
        if !styleMask.contains(.fullScreen), !collectionBehavior.contains(.canJoinAllSpaces) {
            collectionBehavior.insert(.moveToActiveSpace)
        }
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isMiniaturized { self.deminiaturize(nil) }
                let active = activate()
                self.makeKeyAndOrderFront(nil)
                // Activation is asynchronous and can be declined for an accessory app.
                // Raise just this window once at its normal level.
                if !active { self.orderFrontRegardless() }
            }
        }
    }
}
