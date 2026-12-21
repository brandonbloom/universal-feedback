import SwiftUI
import Carbon.HIToolbox

@main
struct FeedbackApp: App {
    @NSApplicationDelegateAdaptor(MenuAgent.self) var agent
    var body: some Scene { Settings { EmptyView() } }
}

// Launch Services can start a second build from another checkout. Hold the
// same per-user lock across builds, including when both launch concurrently.
final class InstanceLock {
    private let descriptor: Int32

    init?(_ file: URL) {
        let descriptor = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }
}

@MainActor
final class MenuAgent: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    static private(set) weak var running: MenuAgent?
    private var restoration: Task<Void, Never>?
    private var instance: InstanceLock?
    private let model = Composer()
    private let recent = RecentFeedback()
    private var updateTimer: Timer?
    private var item: NSStatusItem!
    private lazy var stopRecording = NSMenuItem(title: "Stop Recording", action: #selector(stopCapture), keyEquivalent: "")
    private lazy var cancelRecording = NSMenuItem(title: "Cancel Capture", action: #selector(cancelCapture), keyEquivalent: "")
    private var quickCapture: Task<Void, Never>?
    private lazy var screenshot = NSMenuItem(title: "New Feedback with Screenshot…",
                                             action: #selector(captureDisplay), keyEquivalent: "")
    private var shortcut: EventHotKeyRef?
    private lazy var window: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: Editor(model: model) { [weak self] in
            self?.window.close()
        }))
        window.delegate = self
        window.title = "Universal Feedback"
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 560, height: 590))
        window.center()
        return window
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let identifier = "com.fulbloom.ufb.mac"
        let current = NSRunningApplication.current
        // Older builds predate the lock. Leave their drafts and destination intact.
        let previous = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .first { other in
                other.processIdentifier != current.processIdentifier && !other.isTerminated &&
                (other.launchDate ?? .distantPast) < (current.launchDate ?? .distantFuture)
            }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(identifier + ".lock")
        guard previous == nil, let lock = InstanceLock(file) else {
            previous?.activate(options: [])
            NSApp.terminate(nil)
            return
        }
        instance = lock
        NSApp.setActivationPolicy(.accessory)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "bubble.left.and.text.bubble.right",
                                     accessibilityDescription: "Universal Feedback")
        let menu = NSMenu()
        menu.delegate = self
        for control in [stopRecording, cancelRecording] {
            control.target = self
            menu.addItem(control)
        }
        let capture = menu.addItem(withTitle: "Compose Feedback…", action: #selector(show), keyEquivalent: "")
        capture.target = self
        screenshot.target = self
        menu.addItem(screenshot)
        model.didStartDraft = { [weak self] in
            // A hidden composer gets its suggestion when presented instead.
            guard let self, self.window.isVisible else { return }
            self.model.suggestForFreshDraft()
        }
        recent.install(in: menu, composer: model) { [weak self] in self?.presentComposer() }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Universal Feedback", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let agent = Unmanaged<MenuAgent>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in agent.show() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), nil)
        if installed == noErr,
           RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(cmdKey | optionKey | shiftKey),
                               EventHotKeyID(signature: 0x55464231, id: 1),
                               GetApplicationEventTarget(), 0, &shortcut) == noErr {
            capture.title += "    ⌥⇧⌘F"
        }

        // A local demo opens the composer without sampling the foreground app.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if let port = arguments["UFBPort"] as? String, LocalTransport.endpoint(port: port) != nil {
            model.configureReceiver(port: port, approval: Approval(arguments: arguments))
            recent.restore(from: model.approval)
            if let path = arguments["UFBManagedBuild"] as? String {
                monitorBuild(URL(fileURLWithPath: path))
            } else {
                window.presentFeedbackWindow()
            }
        }
        restoration = Task { await model.restoreDrafts(from: DraftStore()) }
        MenuAgent.running = self
    }

    func composeFromShortcut(_ message: String) async throws {
        await restoration?.value
        guard quickCapture == nil, window.attachedSheet == nil,
              await model.startShortcutDraft(message) else { throw DraftIntentError.unavailable }
        window.presentFeedbackWindow()
    }

    // The local supervisor relaunches through an atomically updated symlink.
    // A manually closed window can still hold an unsent draft.
    private func monitorBuild(_ link: URL) {
        let running = link.resolvingSymlinksInPath()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, link.resolvingSymlinksInPath() != running,
                      FileManager.default.isExecutableFile(atPath: link.appendingPathComponent("Contents/MacOS/Feedback").path),
                      !self.window.isVisible, !self.recent.isShowingDetail,
                      self.model.canRestartForUpdate else { return }
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Dock clicks and Cmd-Tab must not start a draft or sample the display.
        if !flag {
            if window.isMiniaturized { window.presentFeedbackWindow() }
            else { recent.restoreMinimizedWindow() }
        }
        return false
    }

    @objc func show() {
        if model.report == nil, model.draft.app == nil,
           let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let version = app.bundleURL.flatMap { Bundle(url: $0) }?
                .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            model.suggestion = [app.localizedName, app.bundleIdentifier, version]
                .compactMap { $0 }.joined(separator: " · ")
        }
        presentComposer()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        stopRecording.isHidden = model.capture.seconds == nil || model.capture.finishing
        cancelRecording.isHidden = !model.capture.active && quickCapture == nil
        screenshot.isHidden = quickCapture != nil || model.library == nil || model.busy || model.capture.active || window.attachedSheet != nil
    }

    @objc private func stopCapture() { model.capture.stop() }
    @objc private func cancelCapture() {
        quickCapture?.cancel()
        model.capture.cancel()
    }

    @objc private func captureDisplay() {
        guard quickCapture == nil, !model.busy, !model.capture.active, window.attachedSheet == nil else { return }
        let target = CaptureTarget.currentDisplay()
        // Default mode resumes after the menu stops tracking. Give its fade-out
        // time to finish before reading the display or raising the composer.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.quickCapture == nil else { return }
                self.quickCapture = Task {
                    defer { self.quickCapture = nil }
                    let present = await self.model.quickScreenshot {
                        try await Task.sleep(for: .milliseconds(200))
                        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
                            throw Problem("No screenshot. Check Screen Recording in System Settings → Privacy & Security, then try again.")
                        }
                        try Task.checkCancellation()
                        return try await ScreenCapture.screenshots(target.filters(), limit: ScreenCapture.maxBytes)
                    }
                    if present { self.window.presentFeedbackWindow() }
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        FeedbackAppPolicy.close(window)
        quickCapture?.cancel()
        model.capture.reset()
        if !model.busy { Task { await model.flushDraft() } }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard instance != nil else { return .terminateNow }
        guard !model.busy else { return .terminateCancel }
        guard model.needsSave else { return .terminateNow }
        model.busy = true
        Task {
            let saved = await model.flushDraft()
            model.busy = false
            if !saved { window.presentFeedbackWindow() }
            sender.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { model.capture.reset() }

    private func presentComposer() {
        guard quickCapture == nil else { return }
        if !window.isVisible {
            model.suggestForFreshDraft()
        }
        window.presentFeedbackWindow()
    }
}

extension Composer {
    func suggestForFreshDraft(permitted: () -> Bool = CGPreflightScreenCaptureAccess) {
        guard !hasDraft, !busy else { return }
        capture.suggest(target: .currentDisplay(), permitted: permitted)
    }
}
