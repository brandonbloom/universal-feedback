#if os(iOS)
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What the buttons and menus around a draft are doing.
@_spi(Apps) @MainActor @Observable public final class DraftTools {
    public let cursor: MessageCursor
    /// Something is on its way, so nothing else can start.
    public var busy = false
    public var status = ""
    /// Why the last try to finish stopped. It stays beside the button.
    public var problem: String?
    /// Something else went wrong.
    public var error: String?
    /// The draft is going away, so nothing may change it.
    public var closing = false

    /// Changes when the cursor should move, because the text views update only for something new.
    var focusRequest = 0
    var canPaste = false
    var viewing: Attachment?
    var annotating: Attachment?
    var choosesFile = false
    var choosesPhotos = false
    var photos: [PhotosPickerItem] = []
    var document: ExportDocument?
    var exporting = false

    public init(_ draft: some ComposedDraft) {
        // An empty draft starts in the message.
        cursor = MessageCursor(focus: !draft.isSettled && draft.message.isEmpty && draft.files.isEmpty ? MessagePosition() : nil)
    }

    /// Ask the person where to save a file.
    public func save(_ document: ExportDocument) {
        self.document = document
        exporting = true
    }

    func opener(_ file: Attachment) -> (() -> Void)? {
        guard file.info.mediaType.hasPrefix("image/") else { return nil }
        return { [self] in viewing = file }
    }

    /// Continue the message after everything in it.
    func write(after draft: some ComposedDraft) {
        cursor.focus = draft.document.end
        focusRequest += 1
    }

    // One picture continues the story where the person is writing. Several at once make a gallery.
    func add(_ files: [Attachment], to draft: Binding<some ComposedDraft>) {
        draft.wrappedValue.files.append(contentsOf: files)
        if files.count == 1 { cursor.focus = draft.wrappedValue.place(files[0], at: cursor.position) }
    }

    func paste(_ providers: [NSItemProvider], into draft: Binding<some ComposedDraft>) {
        guard !busy, !draft.wrappedValue.isSettled, !closing, !providers.isEmpty else { return }
        busy = true
        status = "Pasting images"
        Task {
            defer { busy = false }
            do {
                let files = try await draft.wrappedValue.pastedImages(providers)
                guard !closing, !draft.wrappedValue.isSettled else { return }
                add(files, to: draft)
            } catch { self.error = error.localizedDescription }
        }
    }

    func load(_ items: [PhotosPickerItem], into draft: Binding<some ComposedDraft>) {
        guard !items.isEmpty else { return }
        busy = true
        status = items.count == 1 ? "Loading photo" : "Loading photos"
        Task {
            defer { busy = false; photos = [] }
            do {
                // Stage every photo so a failure never leaves part of the selection.
                var staged = draft.wrappedValue
                let count = staged.files.count
                for item in items {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw FileLimit() }
                    try staged.attachImage(data, name: staged.files.isEmpty ? "Photo" : "Photo \(staged.files.count + 1)")
                }
                add(Array(staged.files.dropFirst(count)), to: draft)
            } catch { self.error = error.localizedDescription }
        }
    }

    func attach(_ choice: Result<URL, Error>, to draft: Binding<some ComposedDraft>) {
        do {
            var staged = draft.wrappedValue
            try staged.attach(contentsOf: choice.get())
            add(Array(staged.files.suffix(1)), to: draft)
        } catch { self.error = error.localizedDescription }
    }
}

@_spi(Apps) public extension View {
    /// Everything that ``DraftTools`` opens over a draft.
    func draftTools(_ tools: DraftTools, draft: Binding<some ComposedDraft>) -> some View {
        modifier(DraftToolbox(tools: tools, draft: draft))
    }
}

private struct DraftToolbox<Draft: ComposedDraft>: ViewModifier {
    @Bindable var tools: DraftTools
    @Binding var draft: Draft

    func body(content: Content) -> some View {
        content
            .fileExporter(isPresented: $tools.exporting, document: tools.document, contentType: tools.document?.type ?? .data,
                          defaultFilename: tools.document?.filename) { result in
                tools.document = nil
                if case .failure(let failure) = result { tools.error = failure.localizedDescription }
            }
            .photosPicker(isPresented: $tools.choosesPhotos, selection: $tools.photos,
                          maxSelectionCount: max(1, FileLimit.count - draft.files.count),
                          selectionBehavior: .ordered, matching: .images)
            .fileImporter(isPresented: $tools.choosesFile, allowedContentTypes: [.data]) { tools.attach($0, to: $draft) }
            .onChange(of: tools.photos) { _, items in tools.load(items, into: $draft) }
            .fullScreenCover(item: $tools.viewing) { file in
                if let image = file.previewImage { ImageViewer(image: image, name: file.info.name) }
                else {
                    ContentUnavailableView { Text("Preview unavailable") } actions: {
                        Button("Done") { tools.viewing = nil }
                    }
                }
            }
            .sheet(item: $tools.annotating) { file in
                MediaCommentEditor(target: file, notes: draft.notes) { notes in
                    guard !draft.isSettled, !tools.busy, draft.files.contains(where: { $0.id == file.id }) else { throw FileLimit() }
                    draft.notes = notes
                }
            }
            .failure($tools.error)
    }
}

@_spi(Apps) public struct ExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    let filename: String
    let type: UTType

    public init(bundle: Data, title: String?) {
        data = bundle
        filename = FeedbackTitle.bundleFilename(title)
        type = UTType(filenameExtension: "ufb", conformingTo: .data) ?? .data
    }

    public init(file: Attachment) {
        data = file.bytes
        filename = file.exportName
        type = UTType(filenameExtension: (filename as NSString).pathExtension, conformingTo: .data) ?? .data
    }

    public init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
        filename = configuration.file.preferredFilename ?? "Attachment"
        type = configuration.contentType
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif
