import SwiftUI

/// Where the guide sits and how it gets there.
enum GuideLayout {
    static let height: CGFloat = 104
    static let flight: TimeInterval = 0.7
    /// Room around the card for its shadow.
    static let margin: CGFloat = 20
    // The guide lines its app row up with the rows in the privacy list and
    // hangs a little over the sidebar, where the Back button goes.
    private static let sidebar: CGFloat = 219
    private static let overhang: CGFloat = 32
    private static let inset: CGFloat = 8
    // Just under a list of seven apps, measured on macOS 27. Nothing tells us
    // where the list really ends without Accessibility access.
    private static let listEnd: CGFloat = 436

    static func dock(in settings: CGRect, visible: CGRect) -> CGRect {
        let width = max(420, settings.width - sidebar + overhang - inset)
        let x = settings.maxX - inset - width
        let y = max(settings.maxY - listEnd - height, settings.minY + inset)
        return CGRect(x: min(max(x, visible.minX + inset), max(visible.minX + inset, visible.maxX - width - inset)),
                      y: max(y, visible.minY + inset), width: width, height: height)
    }

    /// A critically damped spring, from 0 to 1.
    static func progress(after elapsed: TimeInterval) -> CGFloat {
        guard elapsed < flight else { return 1 }
        let speed = 2 * Double.pi / flight * max(0, elapsed)
        return CGFloat(1 - exp(-speed) * (1 + speed))
    }

    /// The center of the guide along an arc from the button to its dock.
    static func center(from source: CGRect, to target: CGRect, progress p: CGFloat) -> CGPoint {
        let start = CGPoint(x: source.midX, y: source.midY), end = CGPoint(x: target.midX, y: target.midY)
        let lift = min(140, max(40, hypot(end.x - start.x, end.y - start.y) * 0.18))
        let top = CGPoint(x: (start.x + end.x) / 2, y: max(start.y, end.y) + lift), q = 1 - p
        return CGPoint(x: q * q * start.x + 2 * q * p * top.x + p * p * end.x,
                       y: q * q * start.y + 2 * q * p * top.y + p * p * end.y)
    }
}

/// Trails the window it follows on a spring. Window positions arrive in uneven
/// steps during a drag, and the spring turns them into one fluid motion.
struct GuideFollower {
    private static let response: TimeInterval = 0.2
    private(set) var frame: CGRect
    private var velocity = CGVector.zero

    init(_ frame: CGRect) { self.frame = frame }

    mutating func follow(_ target: CGRect, for elapsed: TimeInterval) {
        frame.size = target.size
        (frame.origin.x, velocity.dx) = Self.spring(frame.minX, velocity.dx, to: target.minX, for: elapsed)
        (frame.origin.y, velocity.dy) = Self.spring(frame.minY, velocity.dy, to: target.minY, for: elapsed)
    }

    /// Solves a critically damped spring exactly, so any frame rate looks the same.
    private static func spring(_ value: CGFloat, _ velocity: CGFloat, to target: CGFloat,
                               for elapsed: TimeInterval) -> (CGFloat, CGFloat) {
        let speed = 2 * CGFloat.pi / response, time = CGFloat(elapsed), decay = exp(-speed * time)
        let offset = value - target, push = velocity + speed * offset
        let next = (offset + push * time) * decay, pace = (velocity - speed * push * time) * decay
        return abs(next) < 0.1 && abs(pace) < 1 ? (target, 0) : (target + next, pace)
    }
}

@MainActor @Observable
final class GuideState {
    enum Step { case drag, done }
    var step: Step
    var dragging = false
    /// The app is in the list, and macOS takes it from here.
    var dropped = false

    init(step: Step = .drag) { self.step = step }
}

/// Opens Screen Recording in System Settings and docks a small panel to the
/// window, holding the app ready to drag into the list. The panel follows the
/// window and vanishes once the app is dropped or access is on.
@MainActor
final class AccessGuide: NSObject {
    static let shared = AccessGuide()

    private var state = GuideState()
    private var panel: NSPanel?
    private var link: CADisplayLink?
    private var activity: NSObjectProtocol?
    private var opening: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    private var granted: @Sendable () -> Bool = { ScreenAccess.granted }
    private var completion: ((Bool) -> Void)?
    private var source: CGRect?
    private var opened = Date()
    private var settings = SettingsTracker()
    private var seenSettings = false
    private var follower: GuideFollower?
    /// Time spent on the current flight. A slow frame pauses it, never skips it.
    private var flight: TimeInterval = 0
    private var landed = false
    /// Time since a drop with no password prompt up and access still off.
    private var waiting: TimeInterval = 0
    private var leaving: Bool?
    private var shown: TimeInterval?
    private var frames = 0

    var active: Bool { completion != nil }

    /// Calls back with true once access is on, or false if the person goes back
    /// or quits System Settings. `source` is the button to fly from, on screen.
    func present(from source: CGRect?, granted: @escaping @Sendable () -> Bool = { ScreenAccess.granted },
                 completion: @escaping (Bool) -> Void) {
        cancel()
        guard !granted() else { return completion(true) }
        self.granted = granted
        self.completion = completion
        self.source = source
        opened = Date()
        ScreenAccess.rememberRequest()
        // System Settings covers the composer, and macOS slows down covered apps.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                         reason: "Following System Settings")
        opening = Task { [weak self] in
            await ScreenAccess.clearStaleEntry()
            guard !Task.isCancelled, let self else { return }
            NSWorkspace.shared.open(ScreenAccess.pane)
            self.panel = self.makePanel()
            // Ask the screen, because a hidden panel's own link never runs.
            let link = (NSScreen.main ?? NSScreen.screens.first)?
                .displayLink(target: self, selector: #selector(self.step(_:)))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            // Keep following while a menu or a drag runs its own event loop.
            link?.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    func cancel() {
        opening?.cancel()
        opening = nil
        checking?.cancel()
        checking = nil
        link?.invalidate()
        link = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        panel?.orderOut(nil)
        panel = nil
        completion = nil
        state = GuideState()
        settings = SettingsTracker()
        seenSettings = false
        follower = nil
        flight = 0
        landed = false
        waiting = 0
        leaving = nil
        shown = nil
        frames = 0
    }

    private func finish(_ granted: Bool) {
        let completion = completion
        cancel()
        completion?(granted)
    }

    private func leave(granted: Bool) {
        guard leaving == nil else { return }
        if !granted { ScreenAccess.forgetRequest() }
        leaving = granted
        flight = 0
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let card = NSHostingView(rootView: AccessGuideView(state: state) { [weak self] in
            self?.leave(granted: false)
        }.padding(GuideLayout.margin))
        // Scale a finished picture of the card in flight. Drawing it at every size stutters.
        let stage = NSView()
        stage.wantsLayer = true
        card.autoresizingMask = [.width, .height]
        stage.addSubview(card)
        panel.contentView = stage
        return panel
    }

    /// Asks off the main thread, so a slow answer never holds up a frame.
    private func checkAccess() {
        guard checking == nil, state.step != .done, leaving == nil else { return }
        checking = Task { [granted, state] in
            let on = await Task.detached { granted() }.value
            guard !Task.isCancelled else { return }
            checking = nil
            guard on, self.state === state, leaving == nil else { return }
            // After a drop the panel is already gone, so don't bring it back.
            if state.dropped { return leave(granted: true) }
            withAnimation(.snappy) { state.step = .done }
            // Leave the confirmation up long enough to notice.
            try? await Task.sleep(for: .seconds(0.9))
            if self.state === state { leave(granted: true) }
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let panel, completion != nil else { return }
        let elapsed = min(1 / 30, max(0, link.targetTimestamp - (shown ?? link.timestamp)))
        shown = link.targetTimestamp
        if frames % 24 == 0 { checkAccess() }
        frames += 1
        let top = NSScreen.screens.first?.frame.height ?? 0
        let (bounds, covered) = settings.next()
        let window = bounds.map { CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) }
        if window != nil {
            seenSettings = true
        } else if seenSettings ? !SettingsWindow.isRunning : Date().timeIntervalSince(opened) > 30 {
            return finish(leaving ?? false)
        }
        if let window {
            let screen = NSScreen.screens.max { area($0.frame, window) < area($1.frame, window) }
            let dock = GuideLayout.dock(in: window, visible: screen?.visibleFrame ?? window)
            if follower == nil || !moves { follower = GuideFollower(dock) } else { follower?.follow(dock, for: elapsed) }
        }
        flight += elapsed
        if let leaving {
            let progress = animates ? 1 - GuideLayout.progress(after: flight) : 0
            guard progress > 0.02, panel.isVisible, !covered, let follower else { return finish(leaving) }
            return place(panel, dock: follower.frame, progress: progress)
        }
        // If the person cancels the password prompt, offer the drag again.
        if state.dropped {
            waiting = covered || !SettingsWindow.isFrontmost ? 0 : waiting + elapsed
            if waiting > 5 { state.dropped = false }
        } else {
            waiting = 0
        }
        // Another app or a password prompt is in front. Come back afterward.
        guard window != nil, !covered, !state.dropped, let follower,
              SettingsWindow.isFrontmost || state.dragging || state.step == .done else {
            panel.orderOut(nil)
            self.follower = nil
            return
        }
        // Fly in once. After a password prompt, the panel is simply back.
        if !panel.isVisible { flight = landed ? GuideLayout.flight : 0 }
        landed = landed || flight >= GuideLayout.flight
        place(panel, dock: follower.frame, progress: animates ? GuideLayout.progress(after: flight) : 1)
    }

    private var moves: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var animates: Bool { source != nil && moves }

    private func area(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        return shared.isNull ? 0 : shared.width * shared.height
    }

    private func place(_ panel: NSPanel, dock: CGRect, progress: CGFloat) {
        let center = GuideLayout.center(from: source ?? dock, to: dock, progress: progress)
        let frame = CGRect(x: center.x - dock.width / 2, y: center.y - dock.height / 2, width: dock.width, height: dock.height)
            .insetBy(dx: -GuideLayout.margin, dy: -GuideLayout.margin)
        if let layer = panel.contentView?.layer {
            // The layer scales around its corner, so shift it back to the center.
            let scale = 0.25 + 0.75 * progress, shift = (1 - scale) / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = progress == 1 ? CATransform3DIdentity : CATransform3DScale(
                CATransform3DMakeTranslation(frame.width * shift, frame.height * shift, 0), scale, scale, 1)
            CATransaction.commit()
        }
        let opacity = min(1, progress * 3)
        if panel.alphaValue != opacity { panel.alphaValue = opacity }
        // Moving alone needs no redraw.
        if panel.frame.size != frame.size { panel.setFrame(frame, display: true) }
        else if panel.frame.origin != frame.origin { panel.setFrameOrigin(frame.origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

struct AccessGuideView: View {
    let state: GuideState
    var app = GuideApp.current
    var animatesArrow = true
    let back: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 3) {
                // Lines up with the Add button under the list.
                marker.frame(width: 24, height: 28)
                message.font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.leading, 51)
            HStack(spacing: 14) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(.primary.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Back to your feedback")
                .accessibilityLabel("Back to your feedback")
                AppRow(app: app)
                    .opacity(state.dragging ? 0 : 1)
                    .background {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .opacity(state.dragging ? 1 : 0)
                    }
                    .overlay {
                        DragSource(app: app) { dragging, dropped in
                            if dropped { state.dropped = true }
                            withAnimation(.snappy(duration: 0.25)) { state.dragging = dragging }
                        }
                        .disabled(state.step == .done)
                    }
            }
        }
        .padding(.leading, 14).padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.12)) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }

    @ViewBuilder private var marker: some View {
        if state.step == .done {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(.green)
                .transition(.scale)
        } else if reduceMotion || !animatesArrow {
            arrow
        } else {
            arrow.phaseAnimator([0, -5]) { view, offset in view.offset(y: offset) } animation: { _ in
                .easeInOut(duration: 0.55)
            }
        }
    }

    private var arrow: some View {
        Image(systemName: "arrowshape.up.fill").font(.system(size: 22)).foregroundStyle(.blue).accessibilityHidden(true)
    }

    private var message: Text {
        let name = Text(verbatim: app.name).bold().foregroundStyle(.primary)
        let use = Text("Screenshots").bold().foregroundStyle(.primary)
        switch state.step {
        case .drag: return Text("Drag \(name) into the list above to allow \(use)")
        case .done: return Text("\(use) are on")
        }
    }
}

struct GuideApp {
    let url: URL
    let name: String
    let icon: NSImage

    @MainActor static let current: GuideApp = {
        let bundle = Bundle.main
        // `swift run` has no bundle, only an executable.
        let url = (bundle.bundleURL.pathExtension == "app" ? bundle.bundleURL : bundle.executableURL ?? bundle.bundleURL)
            .resolvingSymlinksInPath()
        let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        return GuideApp(url: url, name: name ?? url.deletingPathExtension().lastPathComponent,
                        icon: NSWorkspace.shared.icon(forFile: url.path))
    }()
}

private struct AppRow: View {
    let app: GuideApp

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: app.icon).resizable().frame(width: 24, height: 24)
            Text(verbatim: app.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: 38)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.1)) }
    }
}

/// Drags the app itself, exactly as Finder would.
private struct DragSource: NSViewRepresentable {
    let app: GuideApp
    let changed: (_ dragging: Bool, _ dropped: Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeNSView(context: Context) -> DragSourceView { DragSourceView(app: app) }

    func updateNSView(_ view: DragSourceView, context: Context) {
        view.changed = changed
        view.isEnabled = isEnabled
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    private let app: GuideApp
    var changed: (Bool, Bool) -> Void = { _, _ in }
    var isEnabled = true
    private var pressed: NSEvent?

    init(app: GuideApp) {
        self.app = app
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(app.name) app")
        setAccessibilityHelp("Drag this to the list, or use the Add button in System Settings to choose \(app.name).")
    }

    required init?(coder: NSCoder) { nil }

    // System Settings stays in front, so the first press has to count.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { pressed = isEnabled ? event : nil }
    override func mouseUp(with event: NSEvent) { pressed = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, hypot(event.locationInWindow.x - start.locationInWindow.x,
                                         event.locationInWindow.y - start.locationInWindow.y) > 3 else { return }
        pressed = nil
        let row = ImageRenderer(content: AppRow(app: app).frame(width: bounds.width)
            .environment(\.colorScheme, effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light))
        row.scale = window?.backingScaleFactor ?? 2
        let item = NSDraggingItem(pasteboardWriter: app.url as NSURL)
        item.setDraggingFrame(bounds, contents: row.nsImage ?? app.icon)
        beginDraggingSession(with: [item], event: start, source: self).animatesToStartingPositionsOnCancelOrFail = true
        changed(true, false)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        changed(false, !operation.isEmpty)
    }
}

/// Reports where a control is on screen, so the guide can fly out of it.
struct ScreenAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}

extension NSView {
    var screenFrame: CGRect? { window?.convertToScreen(convert(bounds, to: nil)) }
}
