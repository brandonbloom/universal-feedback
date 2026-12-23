import ImageIO
import SwiftUI
import UFB

/// What the receiver says about a sent report.
struct ReportStatus<Actions: View>: View {
    let address: URL
    let didLoad: (TrackedReport) -> Void
    @ViewBuilder let actions: (TrackedReport) -> Actions
    @State private var report: TrackedReport?
    @State private var attempt = 0
    @State private var failure: String?

    // The receiver chose this address. It has to stay on this Mac.
    private var page: URL? {
        report?.page.flatMap(URL.init(string:)).flatMap { LocalReceiver.owns($0, at: address) ? $0 : nil }
    }

    var body: some View {
        Divider()
        Group {
            if let report {
                LabeledContent("Received", value: report.received)
                if let ref = report.ref { LabeledContent("Reference at the receiver", value: ref) }
                if let status = report.status { LabeledContent("Status", value: status) }
                if let missing = report.missing, !missing.isEmpty {
                    Text(verbatim: "Files that haven’t arrived: \(missing.formatted())")
                }
                ForEach(Array((report.messages ?? []).enumerated()), id: \.offset) { _, message in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.isFromTeam ? "Reply" : "You").bold()
                        Text(verbatim: message.text ?? "")
                    }
                }
                actions(report)
                if let page { Link("Open Report in Browser", destination: page) }
            } else if let failure {
                Text(failure)
                Button("Retry") { attempt += 1 }
            } else {
                ProgressView("Loading report…")
            }
        }
        .task(id: attempt) {
            failure = nil
            do {
                let result = try await Connection.direct.report(address)
                guard !Task.isCancelled else { return }
                report = result
                didLoad(result)
            } catch let refusal as RefusedReport where [404, 410].contains(refusal.status) {
                failure = "The receiver no longer has this report."
            } catch {
                if !Task.isCancelled { failure = "Couldn’t load this report. Check the local receiver." }
            }
        }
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

struct AttachmentInspection: View {
    let file: Evidence
    @Environment(\.dismiss) private var dismiss
    @State private var preview: AttachmentPreview?
    @State private var fullSize = false
    @State private var saveFailed = false

    var body: some View {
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
