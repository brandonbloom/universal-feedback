import AppKit

extension NSWindow {
    // Open is an explicit request for keyboard input. Request activation while
    // handling the menu action, then target this window once tracking ends.
    func presentHistoryWindow() {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        NSApp.activate()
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
    func presentFeedbackWindow(activate: @escaping @MainActor () -> Bool = {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        NSApp.activate()
        return NSApp.isActive
    }) {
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
