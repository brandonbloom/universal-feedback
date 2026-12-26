#if os(macOS)
import ImageIO
import SwiftUI

enum AttachmentPreview {
    case image(CGImage)
    case text(String, truncated: Bool)
    case unavailable

    static func decode(_ data: Data, mediaType: String, maxPixels: Int = .max) async -> Self {
        if mediaType.hasPrefix("image/") {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width <= 40_000_000 / height,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: min(maxPixels, max(width, height))
                  ] as CFDictionary) else { return .unavailable }
            return .image(image)
        }
        let prefix = data.prefix(64 * 1024)
        guard !mediaType.hasPrefix("video/"), !prefix.contains(0) else { return .unavailable }
        for count in 0...(prefix.count < data.count ? 3 : 0) {
            if let text = String(data: prefix.dropLast(count), encoding: .utf8) {
                return .text(text, truncated: prefix.count < data.count)
            }
        }
        return .unavailable
    }
}

/// A closer look at a file, with a way to save it.
@_spi(Apps) public struct AttachmentInspection<File: DraftFile>: View {
    let file: File
    @Environment(\.dismiss) private var dismiss
    @State private var preview: AttachmentPreview?
    @State private var fullSize = false
    @State private var saveFailed = false

    public init(file: File) { self.file = file }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: file.info.name).font(.headline).lineLimit(2)
            Group {
                if let preview { content(preview) } else {
                    ProgressView("Opening attachment…")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                if case .image = preview {
                    Button(fullSize ? "Fit to Window" : "Full Size") { fullSize.toggle() }
                }
                Spacer()
                Button("Save As…") { save() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding().frame(width: 600, height: 440)
        .task { preview = await AttachmentPreview.decode(file.bytes, mediaType: file.info.mediaType) }
        .alert("Couldn’t save the file. Choose another location.", isPresented: $saveFailed) {}
    }

    @ViewBuilder private func content(_ preview: AttachmentPreview) -> some View {
        switch preview {
        case .image(let image):
            let picture = Image(image, scale: 1, label: Text(verbatim: file.info.name))
            if fullSize {
                ScrollView([.horizontal, .vertical]) { picture }
            } else {
                picture.resizable().scaledToFit()
            }
        case .text(let text, let truncated):
            ScrollView {
                Text(verbatim: text).font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if truncated { Text("Preview limited to 64 KB. Save for the complete file.") }
            }
        case .unavailable:
            Text("Preview unavailable. Save the file to inspect it.")
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.info.name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try file.bytes.write(to: url, options: .atomic) }
        catch { saveFailed = true }
    }
}
#endif
