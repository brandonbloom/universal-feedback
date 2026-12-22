import ImageIO
import SwiftUI

@objc(ShareViewController) final class ShareViewController: UIViewController {
    override func viewDidLoad() {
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
    @Environment(\.colorScheme) private var colors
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
            Form {
                Section {
                    TextField("What happened?", text: $message, axis: .vertical)
                        .lineLimit(3...12)
                        .focused($writing)
                } footer: {
                    Text("Saves a draft on this device. Open UFB to check it and tap Send.")
                }
                if loading {
                    ProgressView("Adding shared items")
                } else if !files.isEmpty {
                    Section { ForEach(files) { row($0) } }
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.feedbackBackground)
            .navigationTitle("New feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if message == sharedText { cancel() } else { confirmCancel = true }
                    }
                    .confirmationDialog("Discard your message?", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Discard", role: .destructive, action: cancel)
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Draft", action: save)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(loading || empty)
                }
            }
            .alert("Feedback", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
            .task { await load() }
        }
    }

    private func row(_ file: SharedFile) -> some View {
        VStack(alignment: .leading) {
            if file.type.hasPrefix("image/"), let url = items?.url(file) {
                Thumbnail(url: url, height: files.count == 1 ? 240 : 120)
            }
            HStack {
                if !file.type.hasPrefix("image/") {
                    Image(systemName: file.type.hasPrefix("video/") ? "video" : "doc").foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text(verbatim: file.name).lineLimit(2)
                    Text(file.size.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Remove \(file.name)", systemImage: "xmark.circle") { items?.remove(file) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .frame(minWidth: 44, minHeight: 44)
            }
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
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: height)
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
