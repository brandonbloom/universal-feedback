import SwiftUI
import UniformTypeIdentifiers

extension MessageDocument {
    /// After the last thing in the message.
    var end: MessagePosition {
        MessagePosition(after: blocks.last?.id, offset: ((blocks.last?.text ?? opening) as NSString).length)
    }
}

/// One run of text in the message. It grows with its contents and leaves scrolling to the draft.
struct MessageEditor: UIViewRepresentable {
    @Binding var text: String
    let after: UUID?
    let cursor: MessageCursor
    var minimumHeight: CGFloat = 0
    /// Changes when the cursor should move here, because the views update only for something new.
    var focusRequest = 0
    let paste: ([NSItemProvider]) -> Void
    let deleteAbove: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MessageTextView {
        let view = MessageTextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: MessageTextView, context: Context) {
        context.coordinator.parent = self
        view.isEditable = context.environment.isEnabled
        view.pasteImages = paste
        view.deleteAbove = after == nil ? nil : deleteAbove
        view.focus = { [cursor, after] in
            guard let focus = cursor.focus, focus.after == after else { return nil }
            cursor.focus = nil
            cursor.position = focus
            return focus.offset
        }
        // Replacing marked text would interrupt an input method.
        if view.markedTextRange == nil, context.coordinator.replaces(with: text), view.text != text {
            let caret = min(view.selectedRange.location, (text as NSString).length)
            view.text = text
            view.selectedRange = NSRange(location: caret, length: 0)
        }
        view.takeFocus()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MessageTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: max(minimumHeight, ceil(height)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MessageEditor
        /// The draft's text at the last update, then everything typed since.
        private var typed = [""]
        init(_ parent: MessageEditor) { self.parent = parent }

        /// Whether the draft's text was changed elsewhere. Updates can bring back typed text late, after more letters.
        func replaces(with text: String) -> Bool {
            guard let index = typed.firstIndex(of: text) else {
                typed = [text]
                return true
            }
            typed.removeFirst(index)
            return false
        }

        func textViewDidChange(_ view: UITextView) {
            typed.append(view.text)
            parent.text = view.text
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard view.isFirstResponder else { return }
            parent.cursor.position = MessagePosition(after: parent.after, offset: NSMaxRange(view.selectedRange))
        }

        func textViewDidBeginEditing(_ view: UITextView) { textViewDidChangeSelection(view) }
    }
}

final class MessageTextView: UITextView {
    var pasteImages: (([NSItemProvider]) -> Void)?
    var deleteAbove: (() -> Void)?
    var focus: (() -> Int?)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        takeFocus()
    }

    func takeFocus() {
        guard isEditable, window != nil, let offset = focus?() else { return }
        let before = text
        // The view tree is still updating here.
        DispatchQueue.main.async { [weak self] in
            guard let self, window != nil else { return }
            becomeFirstResponder()
            // Moving the cursor now would put the next letter before one just typed.
            guard text == before else { return }
            selectedRange = NSRange(location: min(offset, (text as NSString).length), length: 0)
        }
    }

    // Backspace at the start of the text moves the picture above it to the gallery. Nothing is lost.
    override func deleteBackward() {
        if let deleteAbove, isEditable, selectedRange == NSRange(location: 0, length: 0) { deleteAbove() }
        else { super.deleteBackward() }
    }

    private var pasteboardHasOnlyImages: Bool { UIPasteboard.general.hasImages && !UIPasteboard.general.hasStrings }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), isEditable, UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        guard pasteboardHasOnlyImages, let pasteImages else { return super.paste(sender) }
        pasteImages(UIPasteboard.general.itemProviders.filter {
            $0.registeredContentTypes.contains { $0.conforms(to: .image) }
        })
    }
}
