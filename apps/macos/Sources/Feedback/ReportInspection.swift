import ImageIO
import SwiftUI
import UFB

extension SentFeedback {
    func endpoint(approval: Approval?) -> URL? {
        guard let port else { return approval?.endpoint }
        return LocalTransport.endpoint(port: port)
    }

    func read(using client: Client) async throws -> Submission {
        let report = try await client.read(id)
        let manifest = report.manifest
        guard (manifest.message ?? "").utf8.elementsEqual(message.utf8),
              manifest.title == subject, manifest.artifacts.map(\.name) == files
        else { throw FeedbackError.integrity }
        return report
    }
}

private struct Selection: Identifiable {
    let artifact: Artifact
    var id: UUID { artifact.id }
}

struct ReportInspection: View {
    let entry: SentFeedback
    let endpoint: URL
    @State private var report: Submission?
    @State private var selection: Selection?
    @State private var attempt = 0
    @State private var failure: String?

    private var client: Client { Client(base: endpoint, transport: LocalTransport()) }

    var body: some View {
        Divider()
        Text(verbatim: entry.id.uuidString.lowercased()).font(.caption.monospaced())
        Text(verbatim: endpoint.absoluteString).foregroundStyle(.secondary)
            .task(id: attempt) {
                failure = nil
                do {
                    let result = try await entry.read(using: client)
                    if !Task.isCancelled { report = result }
                } catch {
                    if !Task.isCancelled { failure = inspectionFailure(error) }
                }
            }
            .sheet(item: $selection) { item in
                AttachmentInspection(artifact: item.artifact, reportID: entry.id, client: client)
            }
        if let report {
            details(report)
        } else {
            if !entry.files.isEmpty {
                Text("Attachments").bold()
                Text(verbatim: entry.files.joined(separator: "\n"))
            }
            if let failure {
                Text(failure)
                Button("Retry") { attempt += 1 }
            } else {
                ProgressView("Loading report…")
            }
        }
    }

    @ViewBuilder private func details(_ report: Submission) -> some View {
        let manifest = report.manifest
        Text("Received \(report.received)").font(.caption)
        if let name = manifest.reportingApp, let version = manifest.reportingAppVersion {
            Text("Reporting app · \(name) \(version)")
        }
        if let app = manifest.app { Text("App · \(app)") }
        if let component = manifest.component { Text("Component · \(component)") }
        if let trace = manifest.traceId { Text("Trace · \(trace)") }
        if let source = manifest.titleSource { Text("Title source · \(source)") }
        if !manifest.artifacts.isEmpty { Text("Attachments").bold() }
        ForEach(manifest.artifacts, id: \.id) { file in
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: file.name).bold()
                Text("\(file.mediaType) · \(file.size) bytes · \(file.profile)").font(.caption)
                if let source = file.source { Text("Source · \(source)").font(.caption) }
                DisclosureGroup("File details") {
                    Text(verbatim: file.id.uuidString.lowercased()).font(.caption.monospaced())
                    Text("SHA-256 · \(file.sha256)").font(.caption.monospaced())
                }
                if report.transfers.contains(where: { $0.id == file.id && $0.complete && $0.offset == file.size }) {
                    if file.mediaType.hasPrefix("image/") {
                        InlineImage(artifact: file, reportID: entry.id, client: client) {
                            selection = Selection(artifact: file)
                        }
                    } else {
                        Button("Inspect…") { selection = Selection(artifact: file) }
                            .accessibilityLabel("Inspect \(file.name)")
                    }
                } else {
                    Text("Transfer incomplete")
                    Button("Retry") { self.report = nil; attempt += 1 }
                }
            }
        }
        if !report.notes.isEmpty { Text("Follow-up notes").bold() }
        ForEach(report.notes, id: \.id) { note in Text(verbatim: note.message) }
    }
}

private func inspectionFailure(_ error: Error) -> String {
    switch error {
    case FeedbackError.integrity: "The receiver’s copy failed verification."
    case FeedbackError.response(404): "The receiver no longer has this item."
    default: "Couldn’t load this item. Check the local receiver."
    }
}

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

// Only keep a bounded thumbnail while the report is selected. Opening the
// inspector fetches and verifies the original independently for viewing or saving.
private struct InlineImage: View {
    let artifact: Artifact
    let reportID: UUID
    let client: Client
    let inspect: () -> Void

    @State private var thumbnail: CGImage?
    @State private var failure: String?
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let thumbnail {
                Button(action: inspect) {
                    Image(thumbnail, scale: 2, label: Text(verbatim: artifact.name))
                        .resizable().scaledToFit().frame(maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Enlarge \(artifact.name)")
                .help("Open image viewer")
            } else if loading {
                ProgressView("Loading image…").controlSize(.small)
            } else if let failure {
                Text(failure).foregroundStyle(.secondary)
            }
            Button("Inspect…", action: inspect)
                .accessibilityLabel("Inspect \(artifact.name)")
        }
        .task {
            do {
                let bytes = try await client.download(artifact, from: reportID)
                try Task.checkCancellation()
                let preview = await AttachmentPreview.decode(bytes, mediaType: artifact.mediaType, maxPixels: 960)
                try Task.checkCancellation()
                if case .image(let image) = preview {
                    thumbnail = image
                } else {
                    failure = "Image preview unavailable."
                }
            } catch {
                guard !Task.isCancelled else { return }
                failure = inspectionFailure(error)
            }
            loading = false
        }
    }
}

private struct AttachmentInspection: View {
    let artifact: Artifact
    let reportID: UUID
    let client: Client
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = 0
    @State private var failure: String?
    @State private var data: Data?
    @State private var preview = AttachmentPreview.unavailable
    @State private var fullSize = false
    @State private var saveFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: artifact.name).font(.headline).lineLimit(2)
            Group {
                if data != nil {
                    content
                } else if let failure {
                    VStack {
                        Text(failure)
                        Button("Retry") { attempt += 1 }
                    }
                } else {
                    ProgressView("Downloading and verifying…")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                if case .image = preview {
                    Button(fullSize ? "Fit to Window" : "Full Size") { fullSize.toggle() }
                }
                Spacer()
                Button("Save As…") { save() }.disabled(data == nil)
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding().frame(width: 600, height: 440)
        .task(id: attempt) {
            failure = nil
            do {
                let bytes = try await client.download(artifact, from: reportID)
                try Task.checkCancellation()
                let result = await AttachmentPreview.decode(bytes, mediaType: artifact.mediaType)
                try Task.checkCancellation()
                preview = result
                data = bytes
            } catch {
                if !Task.isCancelled { failure = inspectionFailure(error) }
            }
        }
        .alert("Couldn’t save the file. Choose another location.", isPresented: $saveFailed) {}
    }

    @ViewBuilder private var content: some View {
        switch preview {
        case .image(let image):
            let picture = Image(image, scale: 1, label: Text(verbatim: artifact.name))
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
            Text("Preview unavailable. Save the verified file to inspect it.")
        }
    }

    private func save() {
        guard let data else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = artifact.name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) }
        catch { saveFailed = true }
    }
}
