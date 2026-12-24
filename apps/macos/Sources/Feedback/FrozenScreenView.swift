import AppKit

/// A dimmed picture of one display. Click a window or drag over an area to pick it.
final class FrozenScreenView: NSView {
    private let screen: FrozenScreen
    private let shade = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let label = NSTextField(labelWithString: "")
    private var start: CGPoint?
    private(set) var target: ScreenTarget?
    /// Red marks what will be recorded instead of pictured.
    var recording = false { didSet { show(target) } }
    var pick: ((ScreenTarget) -> Void)?
    var dragging: ((Bool) -> Void)?

    init(screen: FrozenScreen) {
        self.screen = screen
        super.init(frame: CGRect(origin: .zero, size: screen.size))
        let picture = NSImageView(image: NSImage(cgImage: screen.image, size: screen.size))
        picture.imageScaling = .scaleAxesIndependently
        picture.frame = bounds
        picture.autoresizingMask = [.width, .height]
        addSubview(picture)
        let marks = FlippedView(frame: bounds)
        marks.autoresizingMask = [.width, .height]
        marks.wantsLayer = true
        addSubview(marks)
        shade.fillColor = NSColor.black.withAlphaComponent(0.36).cgColor
        shade.fillRule = .evenOdd
        outline.fillColor = nil
        outline.lineWidth = 3
        for part in [shade, outline] {
            part.frame = bounds
            // Follow the pointer without trailing behind it.
            part.actions = ["path": NSNull(), "hidden": NSNull(), "strokeColor": NSNull()]
            marks.layer?.addSublayer(part)
        }
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.wantsLayer = true
        label.layer?.cornerRadius = 6
        addSubview(label)
        show(nil)
        // The form has buttons for people who don’t use the pointer.
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // Dim softly, so it’s clear that this is the same screen as a moment ago.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.18
        for part in [shade, outline] { part.add(fade, forKey: "appear") }
    }

    // The window server and the frozen windows measure from the top left.
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways],
                                       owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) { if start == nil { show(screen.target(at: point(event))) } }
    override func mouseExited(with event: NSEvent) { if start == nil { show(nil) } }

    override func mouseDown(with event: NSEvent) {
        start = point(event)
        show(screen.target(at: point(event)))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let area = screen.target(from: start, to: point(event)) else { return }
        dragging?(true)
        show(area)
    }

    override func mouseUp(with event: NSEvent) {
        guard let start else { return }
        self.start = nil
        dragging?(false)
        let picked = screen.target(from: start, to: point(event)) ?? screen.target(at: point(event))
        show(nil)
        pick?(picked)
    }

    /// Highlight a target, as if the pointer were over it.
    func show(_ target: ScreenTarget?) {
        self.target = target
        let path = CGMutablePath()
        path.addRect(bounds)
        let color: NSColor = recording ? .systemRed : .controlAccentColor
        outline.isHidden = target == nil
        label.isHidden = target == nil
        if let target {
            path.addRect(target.frame)
            outline.path = CGPath(rect: target.frame.insetBy(dx: 1.5, dy: 1.5), transform: nil)
            outline.strokeColor = color.cgColor
            let name = target.app ?? (target.wholeScreen ? "Whole Screen"
                : "\(Int(target.frame.width)) × \(Int(target.frame.height))")
            let text = recording ? "Record \(name)" : name
            label.stringValue = text
            label.layer?.backgroundColor = color.cgColor
            let width = ceil(label.intrinsicContentSize.width) + 14
            // Above the target, or inside it at the top of the display.
            let y = target.frame.minY > 26 ? target.frame.minY - 24 : target.frame.minY + 8
            label.frame = CGRect(x: min(max(4, target.frame.minX), bounds.width - width - 4), y: y, width: width, height: 19)
        }
        shade.path = path
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Floats over everything without taking the focus away from the app underneath.
class QuickPanel: NSPanel {
    private let takesKeys: Bool
    var escape: (() -> Void)?

    init(frame: CGRect, takesKeys: Bool) {
        self.takesKeys = takesKeys
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = takesKeys ? NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1) : .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = takesKeys
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    // A menu can’t cover this: borderless windows are otherwise kept below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        // Escape also cancels an unfinished character from an input method.
        if event.type == .keyDown, event.keyCode == 53, let escape,
           (firstResponder as? NSTextView)?.hasMarkedText() != true { return escape() }
        super.sendEvent(event)
    }

    // The app has no active Edit menu while another app is in front.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard takesKeys, event.type == .keyDown else { return false }
        let action: Selector
        switch (event.modifierFlags.intersection([.command, .shift, .option, .control]), event.charactersIgnoringModifiers?.lowercased()) {
        case (.command, "x"?): action = #selector(NSText.cut(_:))
        case (.command, "c"?): action = #selector(NSText.copy(_:))
        case (.command, "v"?): action = #selector(NSText.paste(_:))
        case (.command, "a"?): action = #selector(NSText.selectAll(_:))
        case (.command, "z"?): action = Selector(("undo:"))
        case ([.command, .shift], "z"?): action = Selector(("redo:"))
        default: return false
        }
        return firstResponder?.tryToPerform(action, with: nil) ?? false
    }
}
