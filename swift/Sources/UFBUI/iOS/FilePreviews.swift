#if os(iOS)
import SwiftUI

extension Attachment {
    /// The whole picture. ``Thumbnails`` has smaller ones.
    var previewImage: UIImage? {
        guard info.mediaType.hasPrefix("image/") else { return nil }
        return UIImage(data: bytes)
    }
}

// Text files show their first lines in place. Pictures have their own views.
struct TextPreview: View {
    let file: Attachment

    var body: some View {
        if !file.isMedia, let text = String(data: file.bytes.prefix(4096), encoding: .utf8), !text.contains("\0") {
            DisclosureGroup(file.bytes.count > 4096 ? "First 4 KiB" : "Preview") {
                Text(verbatim: text).font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.font(.caption)
        }
    }
}

struct ImageViewer: View {
    let image: UIImage
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let size = geometry.size
                let fit = min(size.width / image.size.width, size.height / image.size.height)
                let limit = max(8, 1 / max(fit, 0.0001))
                let scale = fit * min(limit, max(1, zoom * pinch))
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image).resizable()
                        .frame(width: image.size.width * scale, height: image.size.height * scale)
                        .frame(minWidth: size.width, minHeight: size.height)
                        .accessibilityLabel(Text(verbatim: name))
                }
                .simultaneousGesture(MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { zoom = min(limit, max(1, zoom * $0.magnification)) })
                .toolbar {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Zoom out", systemImage: "minus.magnifyingglass") { zoom = max(1, zoom / 2) }
                            .disabled(zoom <= 1)
                        Spacer()
                        Button("Fit") { zoom = 1 }.disabled(zoom <= 1)
                        Spacer()
                        Button("Zoom in", systemImage: "plus.magnifyingglass") { zoom = min(limit, zoom * 2) }
                            .disabled(zoom >= limit)
                    }
                }
            }
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
    }
}
#endif
