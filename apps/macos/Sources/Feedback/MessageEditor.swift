import SwiftUI

struct MessageEditor: NSViewRepresentable {
    @ObservedObject var model: Composer

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = MessageTextView.scrollableTextView()
        let text = scroll.documentView as! MessageTextView
        text.model = model
        text.isRichText = false
        text.allowsUndo = true
        text.font = .preferredFont(forTextStyle: .body)
        text.setAccessibilityLabel("Feedback message")
        text.registerForDraggedTypes(text.registeredDraggedTypes + [.fileURL])
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let text = scroll.documentView as! MessageTextView
        text.isEditable = context.environment.isEnabled
        if text.string != model.draft.message {
            text.string = model.draft.message
            text.undoManager?.removeAllActions(withTarget: text)
        }
    }
}

// Intercept files before AppKit's plain-text editor inserts their paths.
final class MessageTextView: NSTextView {
    weak var model: Composer?

    override func didChangeText() {
        super.didChangeText()
        model?.draft.message = string
    }

    private func fileOperation(_ sender: NSDraggingInfo) -> NSDragOperation? {
        guard sender.draggingPasteboard.types?.contains(.fileURL) == true else { return nil }
        return isEditable && sender.draggingSourceOperationMask.contains(.copy) ? .copy : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileOperation(sender) ?? super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileOperation(sender) ?? super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let operation = fileOperation(sender) else { return super.prepareForDragOperation(sender) }
        return operation == .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let operation = fileOperation(sender) else { return super.performDragOperation(sender) }
        return operation == .copy && attachFiles(from: sender.draggingPasteboard)
    }

    func attachFiles(from pasteboard: NSPasteboard) -> Bool {
        guard let files = pasteboard.readObjects(forClasses: [NSURL.self],
                                                 options: [.urlReadingFileURLsOnly: true]) as? [URL]
        else { return false }
        return model?.attach(files) == true
    }
}
