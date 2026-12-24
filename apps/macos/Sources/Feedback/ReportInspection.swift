import ImageIO
import SwiftUI
import UFB

/// What the receiver says about a sent report.
struct ReportStatus<Actions: View>: View {
    let address: URL
    var connection = Connection.direct
    let didLoad: (TrackedReport) -> Void
    @ViewBuilder let actions: (TrackedReport) -> Actions
    @State private var report: TrackedReport?
    @State private var attempt = 0
    @State private var failure: String?

    // The receiver chose this address. It has to stay on this Mac.
    private var page: URL? {
        report?.page.flatMap(URL.init(string:)).flatMap { LocalReceiver.owns($0, at: address) ? $0 : nil }
    }

    /// Receivers write times for software. Show them as people do.
    private func arrived(_ time: String) -> String {
        let plain = Date.ISO8601FormatStyle()
        let date = (try? plain.parse(time)) ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(time))
        return date?.formatted(date: .abbreviated, time: .shortened) ?? time
    }

    /// The team’s last message is a question until someone answers it.
    private func asks(_ report: TrackedReport, at index: Int) -> Bool {
        report.needsReply == true && index == (report.messages?.count ?? 0) - 1
    }

    var body: some View {
        Divider()
        Group {
            if let report {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let status = report.status {
                        Text(verbatim: status).fontWeight(.semibold)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(report.needsReply == true ? AnyShapeStyle(.orange.opacity(0.18)) : AnyShapeStyle(.tint.opacity(0.14)), in: Capsule())
                            .accessibilityLabel("Status: \(status)")
                    }
                    Text(verbatim: ["Received \(arrived(report.received))", report.ref].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }.font(.callout)
                if let missing = report.missing, !missing.isEmpty {
                    Text(verbatim: "Files that haven’t arrived: \(missing.formatted())")
                }
                ForEach(Array((report.messages ?? []).enumerated()), id: \.offset) { index, message in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(!message.isFromTeam ? "You" : asks(report, at: index) ? "Question" : "Reply").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(verbatim: message.text ?? "")
                    }
                    .padding(10)
                    .background(message.isFromTeam ? AnyShapeStyle(.tint.opacity(0.1)) : AnyShapeStyle(.primary.opacity(0.05)),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: .infinity, alignment: message.isFromTeam ? .leading : .trailing)
                }
                actions(report)
                if let page { Link("Open Report in Browser", destination: page) }
            } else if let failure {
                Text(failure)
                Button("Try Again") { attempt += 1 }
            } else {
                ProgressView("Loading report…").controlSize(.small)
            }
        }
        .task(id: attempt) {
            failure = nil
            do {
                let result = try await connection.report(address)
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
