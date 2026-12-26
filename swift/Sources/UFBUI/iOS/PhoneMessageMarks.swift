#if os(iOS)
import SwiftUI

/// Something in the message with a mark on it: a likely password, or a bar where text was.
private struct TextMark: Equatable {
    let range: NSRange
    /// Nil for text that is already gone.
    var secret: String?
}

/// Draws the marks over a message and offers what to do about each one. The message itself only ever has its words.
@MainActor final class MessageMarks: UIView, @preconcurrency UIEditMenuInteractionDelegate, UIGestureRecognizerDelegate {
    private unowned let text: MessageTextView
    var draft: Binding<any ComposedDraft>?
    /// The file above this text.
    var after: UUID?
    private var marks: [TextMark] = []
    /// A value that someone is still typing isn’t worth a mark yet.
    private var typing = false
    private var pause: Task<Void, Never>?
    private var tapped: TextMark?
    private lazy var menu = UIEditMenuInteraction(delegate: self)

    init(_ text: MessageTextView) {
        self.text = text
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        addInteraction(menu)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not in a storyboard") }

    // MARK: Finding

    func typed() {
        typing = true
        pause?.cancel()
        pause = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            self?.typing = false
            self?.refresh()
        }
        refresh()
    }

    /// The last change was a choice, not typing.
    func settle() {
        pause?.cancel()
        typing = false
        refresh()
    }

    func refresh() {
        let words = text.text ?? "", source = words as NSString, caret = text.selectedRange.location
        let kept = draft?.wrappedValue.secrecy?.kept ?? []
        let secrets = Secrets.ranges(in: words).compactMap { range -> TextMark? in
            let value = source.substring(with: range)
            guard !kept.contains(value), !(typing && caret >= range.location && caret <= NSMaxRange(range)) else { return nil }
            return TextMark(range: range, secret: value)
        }
        marks = secrets + Secrets.marks(in: words).map { TextMark(range: $0) }
        // The text can move without any change to its marks.
        setNeedsDisplay()
        text.accessibilityCustomActions = marks.flatMap { mark in
            actions(mark).map { action in
                // Name the mark by its text, since VoiceOver reads this list apart from the message.
                UIAccessibilityCustomAction(name: mark.secret.map { "\(action.title) “\($0)”" } ?? action.title) { _ in
                    action.run()
                    return true
                }
            }
        }
    }

    // MARK: Drawing

    private func rects(_ range: NSRange) -> [CGRect] {
        guard let range = text.textRange(range) else { return [] }
        return text.selectionRects(for: range).map(\.rect).filter { $0.width > 1 && $0.height > 1 && !$0.isInfinite }
    }

    override func draw(_ rect: CGRect) {
        for mark in marks {
            for rect in rects(mark.range) {
                if mark.secret == nil {
                    // Cover the words, so the bar is the same everywhere.
                    UIColor.systemBackground.setFill()
                    UIRectFill(rect)
                    UIColor.label.setFill()
                    UIBezierPath(roundedRect: rect.insetBy(dx: 1, dy: max(1, rect.height * 0.14)), cornerRadius: 3).fill()
                } else {
                    UIColor.systemRed.withAlphaComponent(0.1).setFill()
                    UIBezierPath(roundedRect: rect.insetBy(dx: -1, dy: 0), cornerRadius: 3).fill()
                    let wave = UIBezierPath(), bottom = rect.maxY - 1.5
                    wave.lineWidth = 1.3
                    wave.move(to: CGPoint(x: rect.minX, y: bottom))
                    var x = rect.minX, up = true
                    while x < rect.maxX {
                        x = min(x + 2.5, rect.maxX)
                        wave.addLine(to: CGPoint(x: x, y: bottom - (up ? 2.5 : 0)))
                        up.toggle()
                    }
                    UIColor.systemRed.setStroke()
                    wave.stroke()
                }
            }
        }
    }

    // MARK: Changing

    private func remove(_ mark: TextMark) {
        guard let value = mark.secret, text.change(mark.range, to: Secrets.mark) else { return }
        draft?.wrappedValue.noteRemoval(of: value, at: mark.range.location, after: after)
        refresh()
    }

    private func keep(_ mark: TextMark) {
        if let value = mark.secret { draft?.wrappedValue.keepSecret(value) }
        refresh()
    }

    private func actions(_ mark: TextMark) -> [(title: String, run: () -> Void)] {
        guard text.isEditable else { return [] }
        if mark.secret != nil {
            return [("Remove", { [weak self] in self?.remove(mark) }), ("Keep", { [weak self] in self?.keep(mark) })]
        }
        guard let original = draft?.wrappedValue.original(at: mark.range.location, after: after) else { return [] }
        return [("Put Back", { [weak self] in
            _ = self?.text.change(mark.range, to: original)
            self?.refresh()
        })]
    }

    // MARK: Tapping

    private func mark(at point: CGPoint) -> TextMark? {
        marks.first { mark in rects(mark.range).contains { $0.insetBy(dx: -6, dy: -8).contains(point) } && !actions(mark).isEmpty }
    }

    /// Everywhere else, touches belong to the text.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { mark(at: point) != nil }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UITapGestureRecognizer && other.view !== self
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        guard let mark = mark(at: point) else { return }
        tapped = mark
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let tapped else { return nil }
        return UIMenu(children: actions(tapped).map { action in UIAction(title: action.title) { _ in action.run() } })
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        tapped.flatMap { rects($0.range).first } ?? .null
    }

    // MARK: Keyboard

    /// The bar that ends at the caret. Backspace takes all of it.
    func bar(endingAt location: Int) -> NSRange? {
        Secrets.marks(in: text.text ?? "").first { NSMaxRange($0) == location }
    }

    /// Carets don’t stop inside a bar.
    func snapped(_ location: Int) -> Int {
        guard let bar = Secrets.marks(in: text.text ?? "").first(where: { location > $0.location && location < NSMaxRange($0) })
        else { return location }
        return location - bar.location < NSMaxRange(bar) - location ? bar.location : NSMaxRange(bar)
    }
}

extension UITextInput {
    func textRange(_ range: NSRange) -> UITextRange? {
        guard let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length) else { return nil }
        return textRange(from: start, to: end)
    }
}
#endif
