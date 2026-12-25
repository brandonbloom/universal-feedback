#if os(macOS)
import SwiftUI

/// Something in the message with a mark on it: a likely password, or a bar where text was.
private struct TextMark: Equatable {
    let range: NSRange
    /// Nil for text that is already gone.
    var secret: String?
}

/// Draws the marks in a message and shows their tips. The message itself only ever has its words.
@MainActor
final class MessageMarks: NSObject, NSPopoverDelegate {
    private unowned let text: MessageTextView
    private var marks: [TextMark] = []
    /// A value that someone is still typing isn’t worth a mark yet.
    private var typing = false
    private var pause: Task<Void, Never>?
    private var popover: NSPopover?
    private var shown: TextMark?
    private var hovered: TextMark?
    private var move: Task<Void, Never>?
    private var overTip = false

    init(_ text: MessageTextView) { self.text = text }

    private func after(_ delay: Duration, _ act: @escaping @MainActor (MessageMarks) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            if let self { act(self) }
        }
    }

    // MARK: Finding

    func typed() {
        typing = true
        pause?.cancel()
        pause = after(.milliseconds(700)) { marks in
            marks.typing = false
            marks.refresh()
        }
        refresh()
    }

    func refresh() {
        let source = text.string as NSString, caret = text.selectedRange().location
        let kept = text.model?.keptSecrets ?? []
        let secrets = Secrets.ranges(in: text.string).compactMap { range -> TextMark? in
            let value = source.substring(with: range)
            guard !kept.contains(value), !(typing && caret >= range.location && caret <= NSMaxRange(range)) else { return nil }
            return TextMark(range: range, secret: value)
        }
        let found = secrets + Secrets.marks(in: text.string).map { TextMark(range: $0) }
        guard found != marks else { return }
        marks = found
        if let shown, !found.contains(shown) { close() }
        text.needsDisplay = true
    }

    // MARK: Drawing

    private func rects(_ range: NSRange) -> [NSRect] {
        guard NSMaxRange(range) <= (text.string as NSString).length,
              let layout = text.layoutManager, let container = text.textContainer else { return [] }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), origin = text.textContainerOrigin
        var rects = [NSRect]()
        layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                       in: container) { rect, _ in rects.append(rect.offsetBy(dx: origin.x, dy: origin.y)) }
        return rects
    }

    func drawBehind() {
        NSColor.systemRed.withAlphaComponent(0.1).setFill()
        for mark in marks where mark.secret != nil {
            for rect in rects(mark.range) { NSBezierPath(roundedRect: rect.insetBy(dx: -1, dy: 0), xRadius: 3, yRadius: 3).fill() }
        }
    }

    func drawInFront() {
        for mark in marks {
            for rect in rects(mark.range) {
                if mark.secret == nil {
                    // Cover the words, so the bar looks the same on every background.
                    NSColor.textBackgroundColor.setFill()
                    rect.fill()
                    NSColor.labelColor.setFill()
                    NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: max(1, rect.height * 0.14)), xRadius: 2, yRadius: 2).fill()
                } else {
                    NSColor.systemRed.setStroke()
                    let wave = NSBezierPath(), bottom = rect.maxY - 1.5
                    wave.lineWidth = 1.2
                    wave.move(to: NSPoint(x: rect.minX, y: bottom))
                    var x = rect.minX, up = true
                    while x < rect.maxX {
                        let next = min(x + 2.5, rect.maxX)
                        wave.line(to: NSPoint(x: next, y: bottom - (up ? 2.5 : 0)))
                        x = next
                        up.toggle()
                    }
                    wave.stroke()
                }
            }
        }
    }

    // MARK: Changing

    private func remove(_ mark: TextMark) {
        close()
        guard let value = mark.secret, text.replace(mark.range, with: Secrets.mark) else { return }
        text.model?.noteRemoval(of: value, at: mark.range.location, after: text.after)
        refresh()
    }

    private func keep(_ mark: TextMark) {
        close()
        if let value = mark.secret { text.model?.keptSecrets.insert(value) }
        refresh()
    }

    private func original(_ mark: TextMark) -> String? {
        mark.secret == nil ? text.model?.original(at: mark.range.location, after: text.after) : nil
    }

    private func putBack(_ mark: TextMark) {
        close()
        if let original = original(mark) { _ = text.replace(mark.range, with: original) }
        refresh()
    }

    private func actions(_ mark: TextMark) -> [(title: String, run: () -> Void)] {
        guard text.isEditable else { return [] }
        if mark.secret != nil {
            return [("Remove", { [weak self] in self?.remove(mark) }), ("Keep", { [weak self] in self?.keep(mark) })]
        }
        return original(mark) == nil ? [] : [("Put Back", { [weak self] in self?.putBack(mark) })]
    }

    private static func title(_ mark: TextMark) -> String {
        mark.secret == nil ? "Removed" : "Looks like a password or key."
    }

    // MARK: Tips

    private func mark(at point: NSPoint) -> TextMark? {
        marks.first { rects($0.range).contains { $0.insetBy(dx: -2, dy: -2).contains(point) } }
    }

    func pointerMoved(to point: NSPoint?) {
        let mark = point.flatMap(mark(at:))
        guard mark != hovered else { return }
        hovered = mark
        move?.cancel()
        move = after(.milliseconds(350)) { marks in
            if let mark, NSEvent.pressedMouseButtons == 0 { marks.show(mark) } else if !marks.overTip { marks.close() }
        }
    }

    func clicked(at point: NSPoint) {
        if text.selectedRange().length == 0, let mark = mark(at: point) { show(mark) }
    }

    private func show(_ mark: TextMark) {
        guard mark != shown, marks.contains(mark), text.window != nil, let rect = rects(mark.range).first else { return }
        close()
        let tip = NSPopover()
        tip.behavior = .semitransient
        tip.animates = false
        tip.delegate = self
        let actions = actions(mark)
        let content = NSHostingController(rootView: HStack(spacing: 8) {
            Text(verbatim: Self.title(mark))
            ForEach(actions.indices, id: \.self) { index in Button(actions[index].title, action: actions[index].run) }
        }
        .fixedSize().padding(10)
        .onHover { [weak self] inside in
            self?.overTip = inside
            if !inside { self?.leaveTip() }
        })
        // Otherwise the popover keeps a width of its own and cuts the buttons off.
        content.sizingOptions = .preferredContentSize
        tip.contentViewController = content
        popover = tip
        shown = mark
        tip.show(relativeTo: rect, of: text, preferredEdge: .maxY)
    }

    private func leaveTip() {
        move?.cancel()
        move = after(.milliseconds(350)) { marks in
            if !marks.overTip, marks.hovered == nil { marks.close() }
        }
    }

    func close() {
        let open = popover
        popover = nil
        shown = nil
        overTip = false
        open?.close()
    }

    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        popover = nil
        shown = nil
        overTip = false
    }

    // MARK: Menu, keyboard and VoiceOver

    func add(to menu: NSMenu, at point: NSPoint) {
        guard let mark = mark(at: point) else { return }
        let actions = actions(mark)
        for (index, action) in actions.enumerated() {
            let item = NSMenuItem(title: action.title, action: #selector(run(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.run
            menu.insertItem(item, at: index)
        }
        if !actions.isEmpty { menu.insertItem(.separator(), at: actions.count) }
    }

    @objc private func run(_ sender: NSMenuItem) { (sender.representedObject as? () -> Void)?() }

    var accessibilityActions: [NSAccessibilityCustomAction] {
        marks.flatMap { mark in
            actions(mark).map { action in
                // Name the mark by its place, since VoiceOver reads this list apart from the text.
                NSAccessibilityCustomAction(name: mark.secret.map { "\(action.title) “\($0)”" } ?? action.title) {
                    action.run()
                    return true
                }
            }
        }
    }

    /// The bar that ends at the caret. Backspace takes all of it.
    func bar(endingAt location: Int) -> NSRange? {
        Secrets.marks(in: text.string).first { NSMaxRange($0) == location }
    }

    /// Carets don’t stop inside a bar.
    func snapped(_ range: NSRange, from old: Int) -> NSRange {
        guard range.length == 0, let bar = Secrets.marks(in: text.string).first(where: {
            range.location > $0.location && range.location < NSMaxRange($0)
        }) else { return range }
        return NSRange(location: old <= bar.location ? NSMaxRange(bar) : bar.location, length: 0)
    }
}
#endif
