import Combine
import SwiftUI
import Carbon.HIToolbox
@_spi(Apps) import UFBUI

@main
struct FeedbackApp: App {
    @NSApplicationDelegateAdaptor(MenuAgent.self) var agent
    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { agent.showSettings() }
                        .keyboardShortcut(",")
                }
            }
    }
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
    private let choices = Choices(.standard)
    private let github = GitHubAccount.tool()
    /// Holds an answer to the team apart from the person’s own drafts.
    private let answers = Composer()
    private let answerStore = DraftStore(directory: URL.applicationSupportDirectory
        .appendingPathComponent("com.fulbloom.ufb.mac/Answers"))
    private let quick = QuickFeedback()
    private var watching: Set<AnyCancellable> = []
    private var housekeeping: Timer?
    private var justSent: (number: String?, until: Date)?
    private let menu = NSMenu()
    private var shownIcon: MenuIcon?
    private var modifierTimer: Timer?
    private var updateTimer: Timer?
    private var item: NSStatusItem!
    private lazy var stopRecording = NSMenuItem(title: "Stop Recording", action: #selector(stopCapture), keyEquivalent: "")
    private lazy var cancelRecording = NSMenuItem(title: "Cancel Capture", action: #selector(cancelCapture), keyEquivalent: "")
    private lazy var compose = NSMenuItem(title: "New Feedback…", action: #selector(newFeedback), keyEquivalent: "")
    private var composeShortcut = false
    #if DEBUG
    private lazy var replay = NSMenuItem(title: "Replay Screen Access Setup",
                                         action: #selector(replayScreenAccess), keyEquivalent: "")
    #endif
    private var shortcut: EventHotKeyRef?
    private lazy var window: NSWindow = {
        let window = NSWindow(feedback: Editor(
            model: model, connection: model.tracker?.connection ?? .direct,
            compact: { [weak self] in self?.continueDraft(leavingFullForm: true) },
            settings: { [weak self] in self?.showSettings() }) { [weak self] in
                self?.window.close()
            }, title: "New Feedback", size: .draftWindow, name: "Draft")
        window.delegate = self
        return window
    }()

    private lazy var settingsWindow: NSWindow = {
        let window = NSWindow(feedback: SettingsView(choices: choices, github: github, plugins: model.plugins),
                              title: "Settings", size: .settingsWindow, name: "Settings")
        window.delegate = self
        return window
    }()

    @objc func showSettings() { settingsWindow.presentFeedbackWindow() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Samples.requested { return Samples.shared.start() }
        #endif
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
            // macOS can reopen the app after a permission change, without the
            // login job's settings and just before the job restarts it. Close
            // that copy so the job's next attempt takes over.
            if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["UFBManagedBuild"] != nil,
               let launched = previous?.launchDate, Date().timeIntervalSince(launched) < 15 {
                previous?.terminate()
            } else {
                previous?.activate(options: [])
            }
            NSApp.terminate(nil)
            return
        }
        instance = lock
        NSApp.setActivationPolicy(.accessory)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(clickIcon)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        let tracker = Tracker(arguments["UFBTracker"] as? String)
        if let tracker {
            for draft in [model, answers] { draft.configure(tracker) }
            quick.connection = tracker.connection
        }
        buildMenu()
        connectQuickFeedback()

        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let agent = Unmanaged<MenuAgent>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in agent.startFeedback() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), nil)
        if installed == noErr,
           RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(cmdKey | optionKey | shiftKey),
                               EventHotKeyID(signature: 0x55464231, id: 1),
                               GetApplicationEventTarget(), 0, &shortcut) == noErr {
            composeShortcut = true
        }
        showModifiers()

        // A local demo opens the composer without sampling the foreground app.
        let port = (arguments["UFBPort"] as? String).flatMap { LocalReceiver.endpoint(port: $0) == nil ? nil : $0 }
        if tracker != nil || port != nil {
            if tracker == nil, let port { model.configureReceiver(port: port, approval: Approval(arguments: arguments)) }
            if let path = arguments["UFBManagedBuild"] as? String {
                monitorBuild(URL(fileURLWithPath: path))
            } else {
                window.presentFeedbackWindow()
            }
        }
        restoration = Task {
            await model.restoreDrafts(from: DraftStore())
            #if DEBUG
            // Open Quick Feedback the way someone without access first sees it.
            if ScreenAccess.takeReplay() { return continueDraft() }
            #endif
            guard ScreenAccess.requestedRecently(), ScreenAccess.granted else { return }
            if let new = ScreenAccess.returnsToNewQuickFeedback() {
                ScreenAccess.forgetRequest()
                return new ? startFeedback(hidingSettings: true) : continueDraft(hidingSettings: true)
            }
            model.capture.accessGranted()
            returnFromSettings(granted: true, relaunching: false)
        }
        MenuAgent.running = self
    }

    private func buildMenu() {
        menu.delegate = self
        for control in [stopRecording, cancelRecording] {
            control.target = self
            menu.addItem(control)
        }
        compose.target = self
        menu.addItem(compose)
        model.didStartDraft = { [weak self] in
            // A hidden composer gets its suggestion when presented instead.
            guard let self, self.window.isVisible || self.recent.isWriting else { return }
            self.model.suggestForFreshDraft()
        }
        if choices.isNew { recent.fill(choices) }
        model.choices = choices
        answers.choices = choices
        model.github = github
        answers.github = github
        recent.replying = Replying(composer: answers, store: answerStore, leftOut: LeftOutStore())
        recent.install(in: menu, composer: model, actions: DraftActions(
            popOut: { [weak self] in self?.presentComposer() },
            bringBack: { [weak self] in self?.window.close() },
            compact: { [weak self] in self?.continueDraft(leavingFullForm: true) },
            settings: { [weak self] in self?.showSettings() }))
        recent.didStopWriting = { [weak self] in self?.stopWriting() }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        #if DEBUG
        replay.target = self
        menu.addItem(replay)
        #endif
        menu.addItem(withTitle: "Quit Universal Feedback", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func connectQuickFeedback() {
        quick.expand = { [weak self] draft in
            guard let self else { return }
            if draft === self.model { self.showDraft() }
            else if let report = draft.question?.report { self.recent.open(report: report) }
            else { self.recent.openHistory() }
        }
        quick.didMove = { [weak self] in self?.locateDraft() }
        quick.allow = { [weak self] draft, source in
            if draft === self?.model { ScreenAccess.returnToQuickFeedback(new: !draft.hasDraft) }
            AccessGuide.shared.present(from: source) { granted in
                guard let self else { return }
                if granted, ScreenAccess.needsRelaunch, self.relaunch() { return }
                ScreenAccess.forgetRequest()
                self.quick.open(draft, hidingSettings: granted)
            }
        }
        quick.didClose = { [weak self] draft in
            Task {
                await draft.flushDraft()
                guard self?.quick.isOpen == false else { return }
                await draft.returnToActiveDraft()
            }
        }
        let record = model.didSend
        model.didSend = { [weak self] report, delivery in
            record?(report, delivery)
            // An email still has to be sent from the mail app.
            if let delivery { self?.showSent(delivery.ref) }
        }
        answers.didSend = { [weak self] reviewed, delivery in
            guard let self else { return }
            if let question = self.answers.question { self.recent.replied(to: question.report, reviewed) }
            self.showSent(delivery?.ref)
        }
        recent.didChange = { [weak self] in self?.showIcon() }
        // These publish before they change. Look once the change is in.
        for draft in [model, answers] {
            draft.objectWillChange.receive(on: DispatchQueue.main)
                .sink { [weak self] in MainActor.assumeIsolated { self?.showIcon() } }.store(in: &watching)
        }
        watchCapture()
        showIcon()
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in await self?.tidy() } }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        housekeeping = timer
        Task { await recent.checkReplies() }
    }

    private func tidy() async {
        await recent.checkReplies()
        recent.prune()
        if !quick.isOpen, !window.isVisible, !window.isMiniaturized, !recent.isWriting { await model.retireDraft() }
    }

    // MARK: Icon

    private func watchCapture() {
        withObservationTracking {
            _ = (model.capture.seconds, answers.capture.seconds)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.showIcon()
                self?.watchCapture()
            }
        }
    }

    private var recorder: CaptureSession? { [model.capture, answers.capture].first { $0.seconds != nil } }
    private var hasActiveDraft: Bool { model.hasDraft && (model.report != nil || Composer.isActive(since: model.activity)) }

    private func showIcon() {
        let icon: MenuIcon
        if let seconds = recorder?.seconds { icon = .recording(seconds: seconds) }
        else if let justSent, justSent.until > Date() { icon = .sent(justSent.number) }
        else { icon = .idle(draft: hasActiveDraft, waiting: !recent.waiting.isEmpty) }
        guard icon != shownIcon else { return }
        shownIcon = icon
        icon.apply(to: item)
    }

    private func showSent(_ reference: String?) {
        justSent = (MenuIcon.number(in: reference), Date().addingTimeInterval(3))
        showIcon()
        Task {
            try? await Task.sleep(for: .milliseconds(3100))
            showIcon()
        }
    }

    @objc private func clickIcon() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if !wantsMenu, let recorder { return recorder.stop() }
        if wantsMenu || hasActiveDraft && !quick.isOpen || !recent.waiting.isEmpty {
            // An attached menu would open on every click.
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if quick.isOpen {
            quick.close()
        } else { startFeedback(video: event?.modifierFlags.contains(.option) == true) }
    }

    // MARK: Quick Feedback

    /// Always a new draft. The one before it stays active until this one has something in it.
    func startFeedback(video: Bool = false, afterMenu: Bool = false, hidingSettings: Bool = false) {
        guard !quick.isOpen else { return quick.focus() }
        guard !hasSheet, !model.capture.active, !AccessGuide.shared.active else {
            return window.isVisible || recent.isWriting ? showDraft() : ()
        }
        let app = Self.frontApp()
        quick.open(model, video: video, afterMenu: afterMenu, hidingSettings: hidingSettings) { [weak self] in
            guard let self else { return false }
            // Returning from System Settings starts this at the end of the restoration itself.
            if !hidingSettings { await self.restoration?.value }
            guard await self.model.newDraft(suggestCapture: false, keepingActive: true) else { return false }
            self.model.suggestion = app
            return true
        }
        if window.isVisible || window.isMiniaturized { window.close() }
    }

    private func continueDraft(leavingFullForm: Bool = false, afterMenu: Bool = false, hidingSettings: Bool = false) {
        guard !quick.isOpen else { return quick.focus() }
        guard !hasSheet, !model.busy, !model.capture.active else { return }
        if !leavingFullForm, window.isVisible || window.isMiniaturized || recent.isWriting { return showDraft() }
        quick.open(model, afterMenu: afterMenu, hidingSettings: hidingSettings)
        if leavingFullForm { window.close() }
    }

    private var hasSheet: Bool { window.attachedSheet != nil || recent.hasSheet }

    /// Bring the draft forward where it is.
    private func showDraft() {
        if recent.isWriting { recent.openHistory() } else { window.presentFeedbackWindow() }
    }

    /// The feedback window lets go of a draft that is open somewhere else.
    private func locateDraft(closing: Bool = false) {
        recent.replyElsewhere = quick.model === answers
        recent.elsewhere = quick.model === model ? .quick : !closing && (window.isVisible || window.isMiniaturized) ? .window : nil
    }

    func windowDidBecomeKey(_ notification: Notification) { locateDraft() }

    private func answer(_ question: Question) {
        guard !quick.isOpen else { return quick.focus() }
        guard !answers.busy, !answers.capture.active else { return }
        quick.open(answers, afterMenu: true) { [answers, answerStore] in
            await answers.openAnswer(to: question, in: answerStore)
        }
    }

    private static func frontApp() -> SelectedApp? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let version = app.bundleURL.flatMap { Bundle(url: $0) }?
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return (app.localizedName ?? app.bundleIdentifier).map { SelectedApp(name: $0, version: version) }
    }

    func composeFromShortcut(_ message: String) async throws {
        await restoration?.value
        guard !quick.isOpen, !hasSheet,
              await model.startShortcutDraft(message) else { throw DraftIntentError.unavailable }
        window.presentFeedbackWindow()
    }

    // The local supervisor relaunches through an atomically updated symlink.
    // Someone often sends several reports in a row, so wait for a pause.
    // A manually closed window can still hold an unsent draft.
    private func monitorBuild(_ link: URL) {
        let running = link.resolvingSymlinksInPath()
        var quiet = QuietPeriod()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let idle = !FeedbackAppPolicy.hasOpenWindow && !AccessGuide.shared.active && !self.quick.isOpen
                    && self.model.canRestartForUpdate && self.answers.canRestartForUpdate
                guard quiet.check(idle: idle), link.resolvingSymlinksInPath() != running,
                      FileManager.default.isExecutableFile(atPath: link.appendingPathComponent("Contents/MacOS/Feedback").path)
                else { return }
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        #if DEBUG
        if Samples.requested { return true }
        #endif
        // Dock clicks and Cmd-Tab must not start a draft or sample the display.
        if !flag {
            if window.isMiniaturized { window.presentFeedbackWindow() }
            else { recent.restoreMinimizedWindow() }
        }
        return false
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        let recording = recorder
        stopRecording.isHidden = recording == nil || recording?.finishing == true
        cancelRecording.isHidden = !model.capture.active && !answers.capture.active
        compose.isHidden = quick.isOpen || model.capture.active
        for item in menu.items where item.representedObject is WaitingItem { menu.removeItem(item) }
        var waiting: [NSMenuItem] = []
        if !quick.isOpen {
            for reply in recent.waiting.prefix(3) {
                waiting.append(waitingItem(reply.text, detail: reply.question == nil ? "Reply about “\(reply.title)”"
                                           : "Question about “\(reply.title)”",
                                           image: reply.question == nil ? "bubble.left" : "questionmark.bubble") { [weak self] in
                    if let question = reply.question { self?.answer(question) } else { self?.recent.open(report: reply.report) }
                })
            }
            if hasActiveDraft {
                waiting.append(waitingItem("Continue Your Draft", detail: model.snippet, image: "pencil") { [weak self] in
                    self?.continueDraft(afterMenu: true)
                })
            }
            if !waiting.isEmpty {
                let line = NSMenuItem.separator()
                line.representedObject = WaitingItem {}
                waiting.append(line)
            }
        }
        for item in waiting { menu.insertItem(item, at: menu.index(of: compose)) }
        showModifiers()
    }

    private func waitingItem(_ title: String, detail: String, image: String, action: @escaping () -> Void) -> NSMenuItem {
        let words = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = words.count > 50 ? String(words.prefix(49)) + "…" : words
        let item = NSMenuItem(title: short, action: #selector(openWaiting(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = WaitingItem(action: action)
        item.image = NSImage(systemSymbolName: image, accessibilityDescription: nil)
        if #available(macOS 14.4, *) { item.subtitle = detail } else { item.toolTip = detail }
        return item
    }

    @objc private func openWaiting(_ sender: NSMenuItem) { (sender.representedObject as? WaitingItem)?.action() }

    func menuWillOpen(_ menu: NSMenu) {
        // Menus don’t report modifier keys, and an alternate item would hide the shortcut.
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.showModifiers() }
        }
        RunLoop.main.add(timer, forMode: .eventTracking)
        modifierTimer = timer
    }

    func menuDidClose(_ menu: NSMenu) {
        modifierTimer?.invalidate()
        modifierTimer = nil
    }

    /// Holding Option offers a recording and the testing tools.
    private func showModifiers() {
        let option = NSEvent.modifierFlags.contains(.option)
        let video = option && QuickState.canRecord
        let title = video ? "New Recording…" : "New Feedback…"
        if compose.title != title || compose.keyEquivalent.isEmpty == (composeShortcut && !video) {
            compose.title = title
            compose.keyEquivalent = composeShortcut && !video ? "f" : ""
            compose.keyEquivalentModifierMask = [.command, .option, .shift]
        }
        #if DEBUG
        replay.isHidden = !option || quick.isOpen || model.busy || model.capture.active || AccessGuide.shared.active
        #endif
    }

    // The title is what the person chose, even if they let go of Option on the way.
    @objc private func newFeedback() { startFeedback(video: compose.title == "New Recording…", afterMenu: true) }

    #if DEBUG
    /// Runs the real setup again: access goes off, the app restarts and a draft offers to turn it on.
    @objc private func replayScreenAccess() {
        guard !quick.isOpen, !model.busy, !model.capture.active, !hasSheet else { return }
        Task {
            await ScreenAccess.startReplay()
            if !relaunch() { _ = ScreenAccess.takeReplay() }
        }
    }
    #endif

    @objc private func stopCapture() { recorder?.stop() }
    @objc private func cancelCapture() { for draft in [model, answers] { draft.capture.cancel() } }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        FeedbackAppPolicy.close(closing)
        guard closing === window else { return }
        locateDraft(closing: true)
        stopWriting()
    }

    /// The draft’s window is gone. Keep what is in it.
    private func stopWriting() {
        model.capture.reset()
        ScreenAccess.forgetRequest()
        guard !model.busy, !quick.isOpen else { return }
        Task {
            await model.flushDraft()
            if !quick.isOpen { await model.returnToActiveDraft() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard instance != nil else { return .terminateNow }
        guard !model.busy, !answers.busy else { return .terminateCancel }
        guard model.needsSave || answers.needsSave else { return .terminateNow }
        model.busy = true
        Task {
            let kept = await answers.flushDraft()
            let saved = await model.flushDraft() && kept
            model.busy = false
            if !saved { window.presentFeedbackWindow() }
            sender.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        for draft in [model, answers] { draft.capture.reset() }
    }

    /// Restarts the app so new access applies. The draft is saved on the way
    /// out and the next launch reopens it. Returns false if work is in progress.
    private func relaunch() -> Bool {
        guard !model.busy, !model.capture.active, !quick.isOpen else { return false }
        ScreenAccess.rememberRequest()
        // The login job restarts its own copy.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if arguments["UFBManagedBuild"] == nil {
            guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
            let opener = Process()
            opener.executableURL = URL(fileURLWithPath: "/bin/sh")
            // Wait for this copy to finish saving. Give up if it stays open.
            opener.arguments = ["-c", """
                pid=$1; app=$2; shift 2
                for i in $(seq 100); do
                  kill -0 "$pid" 2>/dev/null || exec /usr/bin/open -n "$app" --args "$@"
                  sleep 0.1
                done
                """, "relaunch", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
                + CommandLine.arguments.dropFirst()
            guard (try? opener.run()) != nil else { return false }
        }
        NSApp.terminate(nil)
        return true
    }

    /// Brings the composer back after a trip to System Settings. With access
    /// newly on, suggest the screenshot that wasn't possible before.
    func returnFromSettings(granted: Bool = false, relaunching: Bool = true) {
        if granted, relaunching, ScreenAccess.needsRelaunch, relaunch() { return }
        if granted, !model.busy, model.report == nil { model.capture.suggest(target: .currentDisplay()) }
        showDraft()
    }

    private func presentComposer() {
        guard !quick.isOpen else { return quick.focus() }
        if !window.isVisible {
            model.suggestForFreshDraft()
        }
        if recent.isWriting { model.cursor.focus = model.cursor.position }
        window.presentFeedbackWindow()
    }
}

/// Marks a menu item that is only there while something waits.
private final class WaitingItem {
    let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
}

extension Composer {
    func suggestForFreshDraft(permitted: () -> Bool = { ScreenAccess.granted }) {
        guard !hasDraft, !busy else { return }
        capture.suggest(target: .currentDisplay(), permitted: permitted)
    }
}
