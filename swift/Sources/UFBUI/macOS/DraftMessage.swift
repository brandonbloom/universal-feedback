#if os(macOS)
import SwiftUI

/// Something that holds a draft while a person writes it.
@_spi(Apps) @MainActor public protocol DraftHost: ObservableObject {
    associatedtype Content: MessageDraft
    var draft: Content { get set }
    var cursor: MessageCursor { get }
    /// Someone is dragging files over the message.
    var receivingFiles: Bool { get set }
    /// Passwords and keys that the person chose to keep in this draft.
    var keptSecrets: Set<String> { get set }
    /// Whether the draft can still change.
    var takesChanges: Bool { get }

    /// What a mark in the message replaced, if this Mac still knows.
    func original(at location: Int, after id: UUID?) -> String?
    /// Called once the mark is in the message.
    func noteRemoval(of value: String, at location: Int, after id: UUID?)
    func pasteImage(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool
    func attach(_ urls: [URL]) -> Bool
    func remove(_ file: Content.File)
}

extension DraftHost {
    func text(after id: UUID?) -> String { draft.document.text(after: id) }
    func setText(_ text: String, after id: UUID?) { draft.setText(text, after: id) }
    func unplace(_ id: UUID) -> MessagePosition? { draft.unplace(id) }
}

/// The files that are open over a draft.
@_spi(Apps) public struct OpenFiles<File: DraftFile> {
    var inspecting: File?
    var playing: File?
    var annotating: File?

    public init() {}

    public mutating func open(_ file: File) {
        if file.isRecording { playing = file } else { inspecting = file }
    }
}

@_spi(Apps) public extension View {
    /// Shows the files that someone opens.
    func openFiles<Host: DraftHost>(_ opened: Binding<OpenFiles<Host.Content.File>>, in model: Host) -> some View {
        sheet(item: opened.annotating) { file in
            MediaCommentEditor(target: file, notes: model.draft.notes) { notes in
                guard model.takesChanges, model.draft.files.contains(where: { $0.id == file.id }) else { throw DraftChanged() }
                model.draft.notes = notes
            }
        }
        .sheet(item: opened.inspecting) { AttachmentInspection(file: $0) }
        .sheet(item: opened.playing) { RecordingPreview(file: $0) }
    }
}

private struct DraftChanged: LocalizedError {
    var errorDescription: String? { "Draft changed. Reopen the attachment." }
}

/// The message with its pictures, and the files below it.
@_spi(Apps) public struct DraftMessage<Host: DraftHost>: View {
    @ObservedObject var model: Host
    @Binding var opened: OpenFiles<Host.Content.File>
    let prompt: String
    let minimumHeight: CGFloat
    let fills: Bool

    /// - Parameters:
    ///   - minimumHeight: The height of the text box while the message has no pictures.
    ///   - fills: Whether the last text box takes the height that is left over.
    public init(model: Host, opened: Binding<OpenFiles<Host.Content.File>>, prompt: String = "What happened?",
                minimumHeight: CGFloat, fills: Bool = false) {
        self.model = model
        _opened = opened
        self.prompt = prompt
        self.minimumHeight = minimumHeight
        self.fills = fills
    }

    public var body: some View {
        let comments = model.draft.commentCounts, last = model.draft.document.blocks.last?.id
        MessageBlocks(draft: $model.draft, comments: comments, prompt: prompt, open: { opener($0) }) { after, _ in
            MessageEditor(model: model, after: after, minimumHeight: last == nil ? minimumHeight : 0, fills: fills && after == last)
        } actions: { actions($0) }
        .font(.title3)
        AttachmentShelves(files: model.draft.files, placed: model.draft.document, comments: comments,
                          open: { opener($0) }, remove: { model.remove($0) },
                          actions: { actions($0) }, detail: { _ in EmptyView() })
    }

    private func opener(_ file: Host.Content.File) -> (() -> Void)? { { opened.open(file) } }

    @ViewBuilder private func actions(_ file: Host.Content.File) -> some View {
        Button("Preview…", systemImage: "eye") { opened.open(file) }
        FileActions(draft: $model.draft, file: file, cursor: model.cursor,
                    annotate: { opened.annotating = file }, remove: { model.remove(file) })
    }
}
#endif
