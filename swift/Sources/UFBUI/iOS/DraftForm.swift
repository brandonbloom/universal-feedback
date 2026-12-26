#if os(iOS)
import SwiftUI

/// The message with its pictures, and the files below it.
@_spi(Apps) public struct DraftMessage<Draft: ComposedDraft>: View {
    @Binding var draft: Draft
    let tools: DraftTools
    let prompt: String

    public init(draft: Binding<Draft>, tools: DraftTools, prompt: String = "What happened?") {
        _draft = draft
        self.tools = tools
        self.prompt = prompt
    }

    public var body: some View {
        let comments = draft.commentCounts
        MessageBlocks(draft: $draft, comments: comments, prompt: prompt, open: tools.opener) { after, text in
            MessageEditor(text: text, draft: $draft, after: after, cursor: tools.cursor, focusRequest: tools.focusRequest,
                          paste: { tools.paste($0, into: $draft) }) {
                if let after { tools.cursor.focus = draft.unplace(after) }
            }
        } actions: { actions($0) }
        AttachmentShelves(files: draft.files, placed: draft.document, comments: comments, open: tools.opener,
                          remove: { draft.remove($0) }, actions: { actions($0) }, detail: { TextPreview(file: $0) })
    }

    @ViewBuilder private func actions(_ file: Attachment) -> some View {
        if let open = tools.opener(file) { Button("Preview", systemImage: "eye", action: open) }
        SaveFileButton(file: file, tools: tools)
        FileActions(draft: $draft, file: file, cursor: tools.cursor, annotate: { tools.annotating = file },
                    remove: { draft.remove(file) })
    }
}

/// Empty space below a draft. Tapping it continues the message.
@_spi(Apps) public struct DraftEnd<Draft: ComposedDraft>: View {
    let draft: Draft
    let tools: DraftTools

    public init(draft: Draft, tools: DraftTools) {
        self.draft = draft
        self.tools = tools
    }

    public var body: some View {
        Color.clear.contentShape(Rectangle())
            .onTapGesture { tools.write(after: draft) }
            .accessibilityHidden(true)
    }
}

/// A message that can’t change anymore, with its files in place.
@_spi(Apps) public struct SettledMessage: View {
    let message: String
    let files: [Attachment]
    let comments: [UUID: Int]
    let tools: DraftTools

    public init(_ message: String, files: [Attachment], comments: [UUID: Int], tools: DraftTools) {
        self.message = message
        self.files = files
        self.comments = comments
        self.tools = tools
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !message.isEmpty {
                MessageReading(message: message, files: files, comments: comments, open: tools.opener) {
                    SaveFileButton(file: $0, tools: tools)
                }
                .textSelection(.enabled)
            }
            AttachmentShelves(files: files, placed: MessageDocument(message), comments: comments, open: tools.opener,
                              remove: nil, actions: { SaveFileButton(file: $0, tools: tools) }, detail: { TextPreview(file: $0) })
        }
    }
}

private struct SaveFileButton: View {
    let file: Attachment
    let tools: DraftTools

    var body: some View {
        Button("Save file…", systemImage: "square.and.arrow.down") { tools.save(ExportDocument(file: file)) }
    }
}

/// Everything that a draft can take, below it.
@_spi(Apps) public struct DraftBar<Draft: ComposedDraft, More: View>: View {
    @Binding var draft: Draft
    let tools: DraftTools
    /// Whether the menu has something to offer.
    let offersMore: Bool
    @ViewBuilder let more: More

    public init(draft: Binding<Draft>, tools: DraftTools, offersMore: Bool, @ViewBuilder more: () -> More) {
        _draft = draft
        self.tools = tools
        self.offersMore = offersMore
        self.more = more()
    }

    public var body: some View {
        @Bindable var tools = tools
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                if tools.busy {
                    BusyLabel(tools: tools)
                } else {
                    Button("Add Photos", systemImage: "photo") { tools.choosesPhotos = true }.frame(width: 48, height: 44)
                    Button("Add a File", systemImage: "paperclip") { tools.choosesFile = true }.frame(width: 48, height: 44)
                    if offersMore { Menu("Add", systemImage: "plus") { more }.frame(width: 48, height: 44) }
                }
            }
            .labelStyle(.iconOnly).imageScale(.large).tint(.primary)
            .modifier(FloatingBar())
            Spacer(minLength: 0)
            // Only when there is a picture to paste. The system asks no question for this button.
            if tools.canPaste, !tools.busy {
                PasteButton(supportedContentTypes: [.image]) { tools.paste($0, into: $draft) }
                    .labelStyle(.titleAndIcon).buttonBorderShape(.capsule)
                    .accessibilityLabel("Paste images")
            }
        }
        .padding(.horizontal, DraftSpace.margin).padding(.vertical, 8)
        .animation(.snappy, value: tools.canPaste)
        .modifier(ClipboardWatch(hasImages: $tools.canPaste))
    }
}

private struct BusyLabel: View {
    let tools: DraftTools

    var body: some View {
        ProgressView { Text(tools.status) }.progressViewStyle(TightProgress()).padding(.horizontal, 10).frame(minHeight: 44)
    }
}

/// What is going on, where there is nothing to add.
@_spi(Apps) public struct BusyBar: View {
    let tools: DraftTools

    public init(tools: DraftTools) { self.tools = tools }

    public var body: some View {
        if tools.busy { BusyLabel(tools: tools).modifier(FloatingBar()).padding(.vertical, 8) }
    }
}

/// What went wrong, right under the button that ran into it.
@_spi(Apps) public struct ProblemBar: View {
    let tools: DraftTools

    public init(tools: DraftTools) { self.tools = tools }

    public var body: some View {
        if let problem = tools.problem {
            HStack(alignment: .firstTextBaseline) {
                ProblemLabel(text: problem)
                Spacer(minLength: 0)
                RemoveButton(name: "message") { tools.problem = nil }.padding(.vertical, -12)
            }
            .padding(.horizontal, DraftSpace.margin).padding(.vertical, 12)
            .background(.bar)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// A new draft: lines such as Subject, the message with its files, and the bar of things to add.
@_spi(Apps) public struct DraftForm<Draft: ComposedDraft, Fields: View, Above: View, Below: View, More: View>: View {
    @Binding var draft: Draft
    let tools: DraftTools
    let offersMore: Bool
    @ViewBuilder let fields: Fields
    @ViewBuilder let above: Above
    @ViewBuilder let below: Below
    @ViewBuilder let more: More
    /// The height that the draft can fill.
    @State private var space: CGFloat = 0

    /// - Parameters:
    ///   - offersMore: Whether `more` has something to add.
    ///   - fields: Lines above the message. They can float over it.
    ///   - above: What the person should see before the message.
    ///   - below: What else leaves with it.
    ///   - more: The menu of less common things to add.
    public init(draft: Binding<Draft>, tools: DraftTools, offersMore: Bool, @ViewBuilder fields: () -> Fields,
                @ViewBuilder above: () -> Above, @ViewBuilder below: () -> Below, @ViewBuilder more: () -> More) {
        _draft = draft
        self.tools = tools
        self.offersMore = offersMore
        self.fields = fields()
        self.above = above()
        self.below = below()
        self.more = more()
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                fields.zIndex(1)
                VStack(alignment: .leading, spacing: 14) {
                    above
                    DraftMessage(draft: $draft, tools: tools)
                    below
                }
                .padding(.horizontal, DraftSpace.margin).padding(.top, 14)
                DraftEnd(draft: draft, tools: tools).frame(minHeight: 60, maxHeight: .infinity)
            }
            .frame(minHeight: space, alignment: .top)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height - $0.safeAreaInsets.top - $0.safeAreaInsets.bottom } action: { space = $0 }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { ProblemBar(tools: tools) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DraftBar(draft: $draft, tools: tools, offersMore: offersMore) { more }
        }
        .animation(.snappy, value: tools.problem)
    }
}
#endif
