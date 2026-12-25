import SwiftUI

/// One run of text in the message. It grows with its contents and leaves scrolling to the draft.
struct MessageEditor: NSViewRepresentable {
    @ObservedObject var model: Composer
    var after: UUID?
    var minimumHeight: CGFloat = 0
    /// Take whatever height is left over.
    var fills = false

    func makeNSView(context: Context) -> MessageTextView {
        let text = MessageTextView(frame: .zero)
        _ = text.layoutManager // Use TextKit 1, as the measuring does.
        text.model = model
        text.after = after
        text.isRichText = false
        text.textContainer?.lineFragmentPadding = 0
        text.textContainerInset = NSSize(width: 0, height: 2)
        text.isVerticallyResizable = false
        text.drawsBackground = false
        text.allowsUndo = true
        text.font = .preferredFont(forTextStyle: .title3)
        text.registerForDraggedTypes(text.registeredDraggedTypes + [.fileURL])
        return text
    }

    func updateNSView(_ text: MessageTextView, context: Context) {
        text.isEditable = context.environment.isEnabled
        let value = model.draft.document.text(after: after)
        if text.string != value {
            let caret = min(text.selectedRange().location, (value as NSString).length)
            text.string = value
            text.setSelectedRange(NSRange(location: caret, length: 0))
            text.undoManager?.removeAllActions(withTarget: text)
        }
        text.takeFocus()
        text.marks.refresh()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MessageTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let needed = max(minimumHeight, nsView.height(fitting: width))
        return CGSize(width: width, height: fills ? max(needed, proposal.height ?? needed) : needed)
    }
}

extension Composer {
    func pasteImage(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard !busy, report == nil else { return false }
        do {
            guard let data = board.data(forType: type) else { throw Problem("Could not read the clipboard image.") }
            try draft.addImage(data)
            place(Array(draft.files.suffix(1)))
            status = ""
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }

    /// Paste files or a picture without the text having the keyboard.
    func pasteFiles(from board: NSPasteboard) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let files = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !files.isEmpty { return attach(files) }
        guard let type = board.availableType(from: [.png, .tiff]) else { return false }
        return pasteImage(from: board, type: type)
    }
}

// Intercept files before AppKit's plain-text editor inserts their paths.
final class MessageTextView: NSTextView {
    weak var model: Composer?
    var after: UUID?
    private(set) lazy var marks = MessageMarks(self)
    private var tracking: NSTrackingArea?

    /// An edit that Undo can take back, like typing.
    func replace(_ range: NSRange, with words: String) -> Bool {
        guard isEditable, NSMaxRange(range) <= (string as NSString).length,
              shouldChangeText(in: range, replacementString: words) else { return false }
        textStorage?.replaceCharacters(in: range, with: words)
        didChangeText()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        marks.drawBehind()
        super.draw(dirtyRect)
        marks.drawInFront()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        marks.pointerMoved(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        marks.pointerMoved(to: nil)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        if let menu { marks.add(to: menu, at: convert(event.locationInWindow, from: nil)) }
        return menu
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        (super.accessibilityCustomActions() ?? []) + marks.accessibilityActions
    }

    /// Measures with a layout of its own. SwiftUI asks about widths that the view never gets,
    /// and changing the view’s own text layout while its window lays out would start that over.
    func height(fitting width: CGFloat) -> CGFloat {
        guard let textStorage else { return 0 }
        let storage = NSTextStorage(attributedString: textStorage), layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = textContainer?.lineFragmentPadding ?? 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let line = layout.defaultLineHeight(for: font ?? .preferredFont(forTextStyle: .title3))
        return ceil(max(line, layout.usedRect(for: container).height)) + 2 * textContainerInset.height
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { marks.close() }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(takeFocus),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
        }
        takeFocus()
    }

    @objc func takeFocus() {
        guard let cursor = model?.cursor, let focus = cursor.focus, focus.after == after,
              isEditable, let window else { return }
        // The view tree is still updating here. A new draft replaces this view, so the
        // request stays set until a view that is still in the window takes it. A closed window
        // keeps its views, so it must not take the caret from a form that is open.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window === window, window.isVisible, cursor.focus == focus else { return }
            cursor.position = focus
            cursor.focus = nil
            window.makeFirstResponder(self)
            let range = NSRange(location: min(focus.offset, (string as NSString).length), length: 0)
            setSelectedRange(range)
            scrollRangeToVisible(range)
        }
    }

    /// Whether a point is in the space below the text, where the closest character is a poor guess.
    private func isBelowText(_ point: NSPoint) -> Bool {
        guard let container = textContainer, let layoutManager else { return false }
        return point.y > textContainerInset.height + layoutManager.usedRect(for: container).maxY
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 1, !event.modifierFlags.contains(.shift), isEditable,
              isBelowText(convert(event.locationInWindow, from: nil)) else {
            super.mouseDown(with: event) // Returns once the button is up.
            if event.clickCount == 1 { marks.clicked(at: convert(event.locationInWindow, from: nil)) }
            return
        }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
    }

    private func remember(_ offset: Int) { model?.cursor.position = MessagePosition(after: after, offset: offset) }

    override func becomeFirstResponder() -> Bool {
        remember(NSMaxRange(selectedRange()))
        return super.becomeFirstResponder()
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let old = selectedRange().location
        let ranges = ranges.map { NSValue(range: marks.snapped($0.rangeValue, from: old)) }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if window?.firstResponder === self { remember(NSMaxRange(selectedRange())) }
    }

    // Backspace at the start of the text moves the picture above it to the gallery. Nothing is lost.
    override func deleteBackward(_ sender: Any?) {
        if selectedRange().length == 0, let bar = marks.bar(endingAt: selectedRange().location) {
            _ = replace(bar, with: "")
            return
        }
        guard let model, let after, isEditable, selectedRange() == NSRange(location: 0, length: 0) else {
            return super.deleteBackward(sender)
        }
        model.cursor.focus = model.draft.unplace(after)
    }

    override func didChangeText() {
        super.didChangeText()
        model?.draft.setText(string, after: after)
        marks.typed()
        remember(NSMaxRange(selectedRange()))
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.png, .tiff] + super.readablePasteboardTypes.filter { $0 != .png && $0 != .tiff }
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .png || type == .tiff else {
            return super.readSelection(from: board, type: type)
        }
        guard let model, isEditable else { return false }
        remember(NSMaxRange(selectedRange()))
        return model.pasteImage(from: board, type: type)
    }

    private func fileOperation(_ sender: NSDraggingInfo) -> NSDragOperation? {
        guard sender.draggingPasteboard.types?.contains(.fileURL) == true else { return nil }
        return isEditable && sender.draggingSourceOperationMask.contains(.copy) ? .copy : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let operation = fileOperation(sender) else { return super.draggingEntered(sender) }
        model?.receivingFiles = operation == .copy
        return operation
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileOperation(sender) ?? super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        model?.receivingFiles = false
        super.draggingExited(sender)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        model?.receivingFiles = false
        super.draggingEnded(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let operation = fileOperation(sender) else { return super.prepareForDragOperation(sender) }
        return operation == .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let operation = fileOperation(sender) else { return super.performDragOperation(sender) }
        guard operation == .copy else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        remember(isBelowText(point) ? (string as NSString).length : characterIndexForInsertion(at: point))
        return attachFiles(from: sender.draggingPasteboard)
    }

    func attachFiles(from pasteboard: NSPasteboard) -> Bool {
        guard let files = pasteboard.readObjects(forClasses: [NSURL.self],
                                                 options: [.urlReadingFileURLsOnly: true]) as? [URL]
        else { return false }
        return model?.attach(files) == true
    }
}
