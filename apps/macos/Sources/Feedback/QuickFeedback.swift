import AppKit
import SwiftUI
import UFB
@_spi(Apps) import UFBUI

/// What the form shows besides the draft.
@MainActor @Observable
final class QuickState {
    /// Record instead of taking pictures.
    var video = false
    /// Holding Option switches for one capture.
    var option = false
    var front: ScreenTarget?
    var whole: ScreenTarget?
    var needsAccess = false
    var notice: String?
    var records: Bool { video != option && Self.canRecord }

    static var canRecord: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }
}

/// A small form over a frozen screen. It works on a draft that the full form can open at any time.
@MainActor
final class QuickFeedback: NSObject {
    let state = QuickState()
    /// The draft in the form. Set from the moment someone asks for the form until it closes, also while recording.
    private(set) var model: Composer? { didSet { if (model == nil) != (oldValue == nil) { didMove?() } } }
    private var opening: Task<Void, Never>?
    private var form: QuickPanel?
    private var screens: [(frozen: FrozenScreen, panel: QuickPanel, view: FrozenScreenView)] = []
    private var border: QuickPanel?
    private var keys: Any?
    private var shown = Date()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    var expand: ((Composer) -> Void)?
    var allow: ((Composer, CGRect?) -> Void)?
    var didClose: ((Composer) -> Void)?
    /// Called when the form takes a draft or lets go of it.
    var didMove: (() -> Void)?

    var isOpen: Bool { model != nil }
    var connection = Connection.direct
    #if DEBUG
    /// Stands in for the real screen.
    var sample: (() -> [FrozenScreen])?
    #endif

    /// - Parameters:
    ///   - afterMenu: Leave time for the menu to fade before the screen freezes.
    ///   - prepare: Puts the right draft in the model. Returning false gives up.
    func open(_ model: Composer, video: Bool = false, afterMenu: Bool = false, hidingSettings: Bool = false,
              prepare: @escaping @MainActor () async -> Bool = { true }) {
        guard self.model == nil else { return focus() }
        self.model = model
        state.video = video
        opening = Task {
            defer { opening = nil }
            if afterMenu { try? await Task.sleep(for: .milliseconds(200)) }
            let frozen = await freeze(hidingSettings: hidingSettings)
            guard await prepare() else {
                self.model = nil
                expand?(model)
                return
            }
            guard self.model === model else { return }
            present(model, frozen)
        }
    }

    /// The shortcut again: come back to the form, or finish a recording.
    func focus() {
        if model?.capture.seconds != nil { model?.capture.stop() }
        form?.makeKeyAndOrderFront(nil)
    }

    private func freeze(hidingSettings: Bool) async -> [FrozenScreen] {
        state.notice = nil
        state.front = nil
        state.whole = nil
        #if DEBUG
        if let sample {
            let frozen = sample()
            state.needsAccess = false
            state.whole = frozen.first?.whole
            state.front = frozen.lazy.compactMap { screen in screen.windows.first.map(screen.target) }.first
            return frozen
        }
        #endif
        state.needsAccess = !CGPreflightScreenCaptureAccess()
        guard !state.needsAccess else { return [] }
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pointer = NSEvent.mouseLocation
        do {
            let frozen = try await FrozenScreen.capture(hidingSettings: hidingSettings)
            state.whole = (frozen.first { NSScreen.with($0.display)?.frame.contains(pointer) == true } ?? frozen.first)?.whole
            state.front = frozen.lazy.compactMap { screen in
                screen.windows.first { $0.pid == app }.map(screen.target)
            }.first
            return frozen
        } catch {
            state.notice = "Couldn’t capture the screen. You can still write, or paste a picture."
            return []
        }
    }

    private func present(_ model: Composer, _ frozen: [FrozenScreen]) {
        for screen in frozen {
            guard let place = NSScreen.with(screen.display) else { continue }
            let panel = QuickPanel(frame: place.frame, takesKeys: false)
            let view = FrozenScreenView(screen: screen)
            view.frame = CGRect(origin: .zero, size: place.frame.size)
            view.recording = state.records
            view.pick = { [weak self] in self?.take($0) }
            view.dragging = { [weak self] in self?.form?.alphaValue = $0 ? 0.12 : 1 }
            panel.contentView = view
            panel.orderFrontRegardless()
            screens.append((screen, panel, view))
        }
        let form = QuickPanel(frame: CGRect(x: 0, y: 0, width: QuickFeedbackForm.width, height: 160), takesKeys: true)
        form.isMovableByWindowBackground = true
        form.title = "Quick Feedback"
        form.escape = { [weak self] in self?.close() }
        let content = NSHostingView(rootView: QuickFeedbackForm(
            model: model, state: state,
            capture: { [weak self] in self?.take($0) },
            allow: { [weak self] in self?.requestAccess(from: $0) },
            expand: { [weak self] in self?.moveToFullForm() },
            close: { [weak self] in self?.close() },
            resize: { [weak self] in self?.fit($0) }, connection: connection))
        content.sizingOptions = [] // The form reports its own size, so the panel can grow upward.
        form.contentView = content
        self.form = form
        place(form, height: 160)
        // A form that opens again after a recording continues where the person was writing.
        model.cursor.focus = model.cursor.position ?? MessagePosition(offset: .max)
        rise(form)
        shown = Date()
        watch()
    }

    private func place(_ form: NSPanel, height: CGFloat) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        form.setFrame(CGRect(x: screen.visibleFrame.midX - QuickFeedbackForm.width / 2, y: screen.visibleFrame.minY + 22,
                             width: QuickFeedbackForm.width, height: height), display: true)
    }

    /// The form comes up to meet the person, and is ready for typing from the first frame.
    private func rise(_ form: NSPanel) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return form.makeKeyAndOrderFront(nil) }
        form.alphaValue = 0
        form.contentView?.wantsLayer = true
        form.makeKeyAndOrderFront(nil)
        let slide = CASpringAnimation(perceptualDuration: 0.28, bounce: 0.12)
        slide.keyPath = "transform.translation.y"
        slide.fromValue = form.contentView?.isFlipped == true ? 18 : -18
        slide.toValue = 0
        form.contentView?.layer?.add(slide, forKey: "rise")
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.14
            form.animator().alphaValue = 1
        }
    }

    // Grow upward from where the person left the form.
    private func fit(_ size: CGSize) {
        guard let form, size.height > 0, form.frame.size != size else { return }
        form.setFrame(CGRect(origin: form.frame.origin, size: size), display: true)
        form.invalidateShadow()
    }

    private func watch() {
        keys = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated {
                self?.state.option = event.modifierFlags.contains(.option)
                self?.showMode()
            }
            return event
        }
        func observe(_ center: NotificationCenter, _ name: Notification.Name) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    if app?.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.leave() }
                }
            }))
        }
        // The picture must never hide the real screen from someone who has moved on.
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification)
        observe(.default, NSApplication.didChangeScreenParametersNotification)
        withObservationTracking { _ = state.video } onChange: { [weak self] in Task { @MainActor in self?.modeChanged() } }
    }

    private func modeChanged() {
        guard form != nil else { return }
        showMode()
        withObservationTracking { _ = state.video } onChange: { [weak self] in Task { @MainActor in self?.modeChanged() } }
    }

    private func showMode() { for screen in screens { screen.view.recording = state.records } }

    private func leave() {
        // Closing the full form first can bring another app forward just as this opens.
        guard let model, Date().timeIntervalSince(shown) > 0.5 else { return }
        if model.busy { removeScreens() } else { close() }
    }

    private func take(_ target: ScreenTarget) {
        guard let model, !model.busy, !model.capture.active, model.report == nil else { return }
        form?.makeKey()
        if state.records { return record(target, model) }
        guard let screen = screens.first(where: { $0.frozen.display == target.display })?.frozen else { return }
        model.capture.perform(model: model, inline: false) {
            let picture = try await Task.detached { try screen.picture(of: target) }.value
            return [picture]
        }
    }

    /// The form steps aside, because a recording needs the live screen.
    private func record(_ target: ScreenTarget, _ model: Composer) {
        removePanels()
        mark(target)
        model.capture.begin(target.live, video: true, model: model, inline: false) { [weak self] in
            guard let self, self.model === model else { return }
            self.border?.orderOut(nil)
            self.border = nil
            self.state.video = false
            self.opening = Task {
                defer { self.opening = nil }
                let frozen = await self.freeze(hidingSettings: false)
                guard self.model === model else { return }
                self.present(model, frozen)
            }
        }
    }

    private func mark(_ target: ScreenTarget) {
        guard let screen = NSScreen.with(target.display) else { return }
        let frame = CGRect(x: screen.frame.minX + target.frame.minX, y: screen.frame.maxY - target.frame.maxY,
                           width: target.frame.width, height: target.frame.height)
        let panel = QuickPanel(frame: target.wholeScreen ? frame : frame.insetBy(dx: -3, dy: -3), takesKeys: false)
        panel.ignoresMouseEvents = true
        let view = NSView()
        view.wantsLayer = true
        view.layer?.borderWidth = 3
        view.layer?.borderColor = NSColor.systemRed.cgColor
        panel.contentView = view
        panel.orderFrontRegardless()
        border = panel
    }

    private func requestAccess(from source: CGRect?) {
        guard let model, !model.busy else { return }
        end()
        allow?(model, source)
    }

    private func moveToFullForm() {
        guard let model, !model.busy, !model.capture.active else { return }
        end()
        model.cursor.focus = model.cursor.position ?? MessagePosition(offset: .max)
        expand?(model)
    }

    /// Close the form and keep the draft.
    func close() {
        guard let model, !model.busy else { return }
        end()
        didClose?(model)
    }

    private func end() {
        opening?.cancel()
        removePanels()
        border?.orderOut(nil)
        border = nil
        model = nil
    }

    private func removeScreens() {
        screens.forEach { $0.panel.orderOut(nil) }
        screens = []
    }

    private func removePanels() {
        removeScreens()
        form?.orderOut(nil)
        form = nil
        state.option = false
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }
}

extension NSScreen {
    static func with(_ display: CGDirectDisplayID) -> NSScreen? {
        screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display }
    }
}
