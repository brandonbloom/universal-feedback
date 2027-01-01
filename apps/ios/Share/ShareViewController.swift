import ImageIO
import SwiftUI

/// The share sheet’s screen. It saves a draft in the app’s group, and the app sends it.
/// Name a subclass as your share extension’s principal class.
open class FeedbackShareController: UIViewController {
    open override func viewDidLoad() {
        super.viewDidLoad()
        // Swiping down would drop the message without asking.
        isModalInPresentation = true
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let host = UIHostingController(rootView: ShareView(providers: providers) { [weak self] saved in
            if saved {
                self?.extensionContext?.completeRequest(returningItems: nil)
            } else {
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            }
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

struct ShareView: View {
    let providers: [NSItemProvider]
    let finish: (Bool) -> Void
    @State private var items: SharedItems?
    @State private var message = ""
    @State private var sharedText = ""
    @State private var loading = true
    @State private var confirmCancel = false
    @State private var error: String?
    @FocusState private var writing: Bool

    private var files: [SharedFile] { items?.draft.files ?? [] }
    private var empty: Bool {
        files.isEmpty && message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TextField("What happened?", text: $message, axis: .vertical)
                        .lineLimit(3...).focused($writing)
                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
                    } else if !files.isEmpty {
                        let pictures = files.filter { $0.type.hasPrefix("image/") }
                        let others = files.filter { !$0.type.hasPrefix("image/") }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: pictures.count == 1 ? 260 : 140), spacing: 12, alignment: .top)],
                                  spacing: 12) { ForEach(pictures) { picture($0, alone: pictures.count == 1) } }
                        ForEach(others) { row($0) }
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.snappy, value: files.map(\.id))
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("New Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if message == sharedText { cancel() } else { confirmCancel = true }
                    }
                    .confirmationDialog("Delete this draft?", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Delete Draft", role: .destructive, action: cancel)
                        Button("Keep Writing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Draft", action: save)
                        .keyboardShortcut(.return, modifiers: .command)
                        .mainButton()
                        .disabled(loading || empty)
                }
            }
            .alert("Feedback", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
            .task { await load() }
        }
    }

    private func picture(_ file: SharedFile, alone: Bool) -> some View {
        Group {
            if let url = items?.url(file) { Thumbnail(url: url, height: alone ? 380 : 180) }
        }
        .overlay(alignment: .topTrailing) {
            Button("Remove \(file.name)", systemImage: "xmark") { items?.remove(file) }
                .labelStyle(.iconOnly).font(.caption.weight(.bold)).buttonStyle(.plain)
                .frame(width: 44, height: 44)
                .background { Circle().fill(.regularMaterial).padding(8) }
                .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ file: SharedFile) -> some View {
        HStack(spacing: 10) {
            Image(systemName: file.type.hasPrefix("video/") ? "video" : "doc").foregroundStyle(.secondary).frame(width: 22)
            Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text(file.size.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary)
            Button("Remove \(file.name)", systemImage: "xmark") { items?.remove(file) }
                .labelStyle(.iconOnly).font(.caption.weight(.semibold)).buttonStyle(.plain).foregroundStyle(.secondary)
                .frame(width: 36, height: 44).contentShape(Rectangle())
        }
    }

    private func load() async {
        guard items == nil else { return }
        defer { loading = false }
        do {
            var result = try SharedItems()
            for provider in providers {
                do { try await result.add(provider) } catch { self.error = ShareIssue.items.localizedDescription }
            }
            items = result
            sharedText = result.draft.message
            // Keep anything typed while the items loaded.
            message = [message, sharedText].filter { !$0.isEmpty }.joined(separator: "\n\n")
            writing = error == nil
        } catch { self.error = ShareIssue.storage.localizedDescription }
    }

    private func cancel() {
        if let items { try? FileManager.default.removeItem(at: items.staging) }
        finish(false)
    }

    private func save() {
        guard let items, let inbox = SharedInbox() else {
            error = ShareIssue.storage.localizedDescription
            return
        }
        do {
            try inbox.add(SharedDraft(message: message, files: files), staged: items.staging)
            finish(true)
        } catch let issue as ShareIssue {
            error = issue.localizedDescription
        } catch { self.error = ShareIssue.storage.localizedDescription }
    }
}

// Decode a small copy. A full photo can exceed the extension's memory limit.
private struct Thumbnail: View {
    let url: URL
    let height: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                let shape = RoundedRectangle(cornerRadius: 9)
                Image(uiImage: image).resizable().scaledToFit().clipShape(shape).overlay(shape.stroke(.separator))
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 100)
            }
        }
        .frame(maxHeight: height)
        .accessibilityHidden(true)
        .task {
            let url = url
            image = await Task.detached {
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                               kCGImageSourceCreateThumbnailWithTransform: true,
                               kCGImageSourceThumbnailMaxPixelSize: 720] as CFDictionary
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
                return UIImage(cgImage: small)
            }.value
        }
    }
}
