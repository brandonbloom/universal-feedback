import SwiftUI

struct MessageEditor: NSViewRepresentable {
    @ObservedObject var model: Composer

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = MessageTextView.scrollableTextView()
        let text = scroll.documentView as! MessageTextView
        text.model = model
        text.isRichText = false
        text.textContainer?.lineFragmentPadding = 0
        text.drawsBackground = false
        scroll.drawsBackground = false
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

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.png, .tiff] + super.readablePasteboardTypes.filter { $0 != .png && $0 != .tiff }
    }

    override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .png || type == .tiff else {
            return super.readSelection(from: board, type: type)
        }
        guard let model, isEditable, !model.busy, model.report == nil else { return false }
        do {
            guard let data = board.data(forType: type) else { throw Problem("Could not read the clipboard image.") }
            try model.draft.addImage(data)
            model.status = ""
            return true
        } catch {
            model.status = error.localizedDescription
            return false
        }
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
