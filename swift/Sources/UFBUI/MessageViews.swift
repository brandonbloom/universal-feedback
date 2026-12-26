import ImageIO
import SwiftUI

// Attachment bytes never change for a given ID. Decode each picture once, not on every keystroke.
@_spi(Apps) @MainActor public enum Thumbnails {
    public static let cache: NSCache<NSUUID, CGImage> = {
        let cache = NSCache<NSUUID, CGImage>()
        cache.countLimit = 32
        return cache
    }()

    public static func image<File: DraftFile>(_ file: File) -> CGImage? {
        guard file.info.mediaType.hasPrefix("image/") else { return nil }
        if let image = cache.object(forKey: file.id as NSUUID) { return image }
        guard let source = CGImageSourceCreateWithData(file.bytes as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1400
              ] as CFDictionary) else { return nil }
        cache.setObject(image, forKey: file.id as NSUUID)
        return image
    }
}

private struct MediaIcon<File: DraftFile>: View {
    let file: File

    var body: some View {
        Image(systemName: file.info.mediaType.hasPrefix("video/") ? "play.rectangle" : "photo")
            .font(.largeTitle).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 100, maxHeight: .infinity)
    }
}

/// Small signs on files that leave changed. Each app decides which files have one.
@_spi(Apps) public struct FileMarks {
    public var mark: @MainActor (UUID) -> AnyView?

    public init(_ mark: @escaping @MainActor (UUID) -> AnyView? = { _ in nil }) { self.mark = mark }
}

private struct FileMarksKey: EnvironmentKey { static let defaultValue = FileMarks() }

@_spi(Apps) public extension EnvironmentValues {
    var fileMarks: FileMarks {
        get { self[FileMarksKey.self] }
        set { self[FileMarksKey.self] = newValue }
    }
}

private struct CommentCount: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count == 1 ? "1 comment" : "\(count) comments")
                .font(.caption.weight(.medium)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                .padding(7)
        }
    }
}

private struct ActionsMenu<Actions: View>: View {
    let name: String
    var overPicture = false
    @ViewBuilder let actions: Actions

    var body: some View {
        // A sent file has nothing to change.
        if Actions.self != EmptyView.self { menu }
    }

    private var menu: some View {
        Menu { actions } label: {
            Label("Actions for \(name)", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                #if os(iOS)
                .frame(width: 44, height: 44)
                #else
                .frame(width: 26, height: 22)
                #endif
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #else
        .tint(.primary)
        #endif
        .fixedSize()
        .background {
            if overPicture {
                #if os(iOS)
                Circle().fill(.regularMaterial).padding(6)
                #else
                RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .windowBackgroundColor))
                #endif
            }
        }
        .padding(overPicture ? 6 : 0)
    }
}

/// A picture between paragraphs. It keeps its natural size until it fills the width.
@_spi(Apps) public struct PlacedMedia<File: DraftFile, Actions: View>: View {
    let file: File
    let comments: Int
    let open: (() -> Void)?
    @ViewBuilder let actions: Actions
    @Environment(\.fileMarks) private var marks

    public init(file: File, comments: Int = 0, open: (() -> Void)?, @ViewBuilder actions: () -> Actions) {
        self.file = file
        self.comments = comments
        self.open = open
        self.actions = actions()
    }

    public var body: some View {
        let image = Thumbnails.image(file)
        let shape = RoundedRectangle(cornerRadius: 9)
        Button { open?() } label: {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: CGFloat(image.width), maxHeight: min(CGFloat(image.height), 340))
                    .contentShape(Rectangle())
            } else {
                VStack(spacing: 0) {
                    MediaIcon(file: file)
                    Text(verbatim: file.info.name).font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(8)
                }
                .frame(height: 150).background(.quaternary.opacity(0.5))
            }
        }
        .buttonStyle(.plain)
        .disabled(open == nil)
        .accessibilityLabel("Preview \(file.info.name)")
        .overlay(alignment: .bottomTrailing) { CommentCount(count: comments).allowsHitTesting(false) }
        .clipShape(shape)
        .overlay(shape.stroke(.separator))
        .overlay(alignment: .bottomLeading) { marks.mark(file.id)?.padding(7) }
        .overlay(alignment: .topTrailing) {
            ActionsMenu(name: file.info.name, overPicture: true) { actions }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

/// A picture outside the message.
@_spi(Apps) public struct GalleryMedia<File: DraftFile, Actions: View>: View {
    let file: File
    let comments: Int
    let open: (() -> Void)?
    let remove: (() -> Void)?
    @ViewBuilder let actions: Actions
    @Environment(\.fileMarks) private var marks

    public init(file: File, comments: Int = 0, open: (() -> Void)?, remove: (() -> Void)?, @ViewBuilder actions: () -> Actions) {
        self.file = file
        self.comments = comments
        self.open = open
        self.remove = remove
        self.actions = actions()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        VStack(alignment: .leading, spacing: 4) {
            Button { open?() } label: {
                Color.primary.opacity(0.05).aspectRatio(1.6, contentMode: .fit)
                    .overlay {
                        if let image = Thumbnails.image(file) {
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                        } else { MediaIcon(file: file) }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(open == nil)
            .accessibilityLabel("Preview \(file.info.name)")
            .overlay(alignment: .bottomTrailing) { CommentCount(count: comments).allowsHitTesting(false) }
            .clipShape(shape)
            .overlay(shape.stroke(.separator))
            .overlay(alignment: .bottomLeading) { marks.mark(file.id)?.padding(7) }
            .overlay(alignment: .topTrailing) {
                ActionsMenu(name: file.info.name, overPicture: true) { actions }
            }
            FileCaption(file: file, remove: remove)
        }
    }
}

@_spi(Apps) public struct FileRow<File: DraftFile, Actions: View>: View {
    let file: File
    let open: (() -> Void)?
    let remove: (() -> Void)?
    @ViewBuilder let actions: Actions

    public init(file: File, open: (() -> Void)?, remove: (() -> Void)?, @ViewBuilder actions: () -> Actions) {
        self.file = file
        self.open = open
        self.remove = remove
        self.actions = actions()
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: file.info.mediaType.hasPrefix("audio/") ? "waveform" : "doc")
                .foregroundStyle(.secondary).frame(width: 22).accessibilityHidden(true)
            if let open {
                Button(action: open) { FileCaption(file: file, remove: nil).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            } else { FileCaption(file: file, remove: nil) }
            ActionsMenu(name: file.info.name) { actions }.foregroundStyle(.secondary)
            if let remove { RemoveButton(name: file.info.name, action: remove) }
        }
    }
}

private struct FileCaption<File: DraftFile>: View {
    let file: File
    let remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: file.info.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(file.bytes.count.formatted(.byteCount(style: .file)))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            if let remove { RemoveButton(name: file.info.name, action: remove) }
        }.font(.callout)
    }
}

@_spi(Apps) public struct RemoveButton: View {
    let name: String
    let action: () -> Void

    public init(name: String, action: @escaping () -> Void) {
        self.name = name
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label("Remove \(name)", systemImage: "xmark")
                .labelStyle(.iconOnly).font(.caption.weight(.semibold))
                #if os(iOS)
                .frame(width: 36, height: 44)
                #else
                .frame(width: 20, height: 20)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove \(name)")
    }
}

/// A titled group that collapses. The count shows only while it is closed.
@_spi(Apps) public struct Shelf<Content: View>: View {
    let title: String
    let count: Int
    @Binding var open: Bool
    @ViewBuilder let content: Content

    public init(title: String, count: Int, open: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        self.count = count
        _open = open
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                    Text(title).font(.callout.weight(.semibold))
                    if !open { Text("\(count)").font(.callout).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                }
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(count)")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityAddTraits(.isHeader)
            if open { content }
        }
    }
}

/// Media in a gallery, then everything else as a list. Skips files the message places.
@_spi(Apps) public struct AttachmentShelves<File: DraftFile, Actions: View, Detail: View>: View {
    let files: [File]
    let placed: MessageDocument
    let comments: [UUID: Int]
    let open: (File) -> (() -> Void)?
    let remove: ((File) -> Void)?
    @ViewBuilder let actions: (File) -> Actions
    @ViewBuilder let detail: (File) -> Detail
    @State private var mediaOpen = true
    @State private var filesOpen = true
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(files: [File], placed: MessageDocument, comments: [UUID: Int], open: @escaping (File) -> (() -> Void)?,
                remove: ((File) -> Void)?, @ViewBuilder actions: @escaping (File) -> Actions,
                @ViewBuilder detail: @escaping (File) -> Detail) {
        self.files = files
        self.placed = placed
        self.comments = comments
        self.open = open
        self.remove = remove
        self.actions = actions
        self.detail = detail
    }

    public var body: some View {
        // Comments travel in their own file. The badge on each picture stands in for it.
        let shown = files.filter { !placed.contains($0.id) }
        let media = shown.filter(\.isMedia)
        let others = shown.filter { !$0.isMedia }
        if !media.isEmpty {
            Divider()
            Shelf(title: "Media", count: media.count, open: $mediaOpen) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: media.count == 1 || typeSize.isAccessibilitySize ? 260 : 150),
                                            spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(media) { file in
                        GalleryMedia(file: file, comments: comments[file.id] ?? 0, open: open(file),
                                     remove: remove.map { remove in { remove(file) } }) { actions(file) }
                    }
                }
            }
        }
        if !others.isEmpty {
            Divider()
            Shelf(title: "Files", count: others.count, open: $filesOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(others) { file in
                        FileRow(file: file, open: open(file), remove: remove.map { remove in { remove(file) } }) {
                            actions(file)
                        }
                        detail(file)
                    }
                }
            }
        }
    }
}

/// The editable message. Each platform supplies its own text view.
@_spi(Apps) public struct MessageBlocks<Draft: MessageDraft, TextBox: View, Actions: View>: View {
    @Binding var draft: Draft
    let comments: [UUID: Int]
    let prompt: String
    let open: (Draft.File) -> (() -> Void)?
    @ViewBuilder let textBox: (UUID?, Binding<String>) -> TextBox
    @ViewBuilder let actions: (Draft.File) -> Actions

    public init(draft: Binding<Draft>, comments: [UUID: Int], prompt: String = "What happened?", open: @escaping (Draft.File) -> (() -> Void)?,
                @ViewBuilder textBox: @escaping (UUID?, Binding<String>) -> TextBox,
                @ViewBuilder actions: @escaping (Draft.File) -> Actions) {
        _draft = draft
        self.comments = comments
        self.prompt = prompt
        self.open = open
        self.textBox = textBox
        self.actions = actions
    }

    public var body: some View {
        let document = draft.document
        VStack(alignment: .leading, spacing: 6) {
            box(after: nil, text: document.opening, prompt: prompt)
                .accessibilityLabel("Feedback message")
            ForEach(document.blocks) { block in
                if let file = draft.files.first(where: { $0.id == block.id }) {
                    PlacedMedia(file: file, comments: comments[file.id] ?? 0, open: open(file)) { actions(file) }
                        // Text that fills a tall window must not take its space from a picture.
                        .fixedSize(horizontal: false, vertical: true)
                }
                box(after: block.id, text: block.text, prompt: block.id == document.blocks.last?.id ? "Keep writing" : "")
                    .accessibilityLabel("Text after \(block.label)")
            }
        }
    }

    private func box(after id: UUID?, text: String, prompt: String) -> some View {
        textBox(id, Binding(get: { draft.document.text(after: id) }, set: { draft.setText($0, after: id) }))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt).foregroundStyle(.tertiary).padding(.top, 2)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

/// The message in a report that can no longer change.
@_spi(Apps) public struct MessageReading<File: DraftFile, Actions: View>: View {
    let message: String
    let files: [File]
    let comments: [UUID: Int]
    let open: (File) -> (() -> Void)?
    @ViewBuilder let actions: (File) -> Actions

    public init(message: String, files: [File], comments: [UUID: Int], open: @escaping (File) -> (() -> Void)?,
                @ViewBuilder actions: @escaping (File) -> Actions) {
        self.message = message
        self.files = files
        self.comments = comments
        self.open = open
        self.actions = actions
    }

    public var body: some View {
        let ids = Set(files.map(\.id))
        let document = MessageDocument(message, knows: ids.contains)
        VStack(alignment: .leading, spacing: 8) {
            if !document.opening.isEmpty { Text(verbatim: document.opening) }
            ForEach(document.blocks) { block in
                if let file = files.first(where: { $0.id == block.id }) {
                    PlacedMedia(file: file, comments: comments[file.id] ?? 0, open: open(file)) { actions(file) }
                }
                if !block.text.isEmpty { Text(verbatim: block.text) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Everything a file's menu can do in a draft. Moving works by pointer, keyboard and touch.
struct FileActions<Draft: MessageDraft>: View {
    @Binding var draft: Draft
    let file: Draft.File
    let cursor: MessageCursor
    let annotate: () -> Void
    let remove: () -> Void

    var body: some View {
        if file.isMedia || file.info.mediaType.hasPrefix("audio/") {
            Button("Annotate…", systemImage: "pencil.tip", action: annotate)
        }
        if draft.document.contains(file.id) {
            move("Move Up", "arrow.up", up: true)
            move("Move Down", "arrow.down", up: false)
            Button("Move to Gallery", systemImage: "square.grid.2x2") { cursor.focus = draft.unplace(file.id) }
        } else if file.isMedia {
            Button("Insert in Message", systemImage: "text.below.photo") {
                cursor.focus = draft.place(file, at: cursor.position)
            }
        }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive, action: remove)
    }

    private func move(_ title: LocalizedStringKey, _ image: String, up: Bool) -> some View {
        let result = draft.document.moving(file.id, up: up)
        return Button(title, systemImage: image) { if let result { draft.message = result.message } }
            .disabled(result == nil)
    }
}

#if DEBUG
/// A synthetic task list for previews and tests.
@_spi(Apps) public func sampleScreenshot(rows: Int = 4) -> Data {
    let width = 810, height = 182 + rows * 58
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: (Double, Double, Double)) {
        context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
        context.fill(CGRect(x: x, y: height - y - h, width: w, height: h))
    }
    let ink = (0.13, 0.19, 0.24), soft = (0.89, 0.92, 0.92)
    box(0, 0, width, height, (1, 1, 1))
    box(0, 0, 194, height, soft)
    box(14, 86, 166, 40, (0.78, 0.86, 0.85))
    for (y, w) in [(38, 90), (100, 70), (146, 48), (192, 84)] { box(28, y, w, 11, ink) }
    box(232, 36, 104, 16, ink)
    box(231, 86, 310, 40, soft)
    box(574, 86, 164, 40, soft)
    box(598, 100, 92, 11, ink)
    for row in 0..<rows {
        box(240, 176 + row * 58, 18, 18, (0.55, 0.62, 0.68))
        box(276, 180 + row * 58, [96, 132, 168, 144][row % 4], 11, ink)
        box(230, 212 + row * 58, 515, 1, soft)
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}
#endif
