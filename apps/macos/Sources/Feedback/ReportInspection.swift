import ImageIO
import SwiftUI
import UFB

/// One message in a report’s thread. It takes the full width, as in an email thread.
struct ThreadMessage<Content: View>: View {
    let author: LocalizedStringKey
    /// It waits for the person.
    var asks = false
    let date: Date?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(author).fontWeight(.semibold).foregroundStyle(asks ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                Spacer()
                if let date {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.secondary)
                }
            }.padding(.top, 4)
            content
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sent report and what the receiver says about it.
struct ReportStatus<Original: View, Added: View>: View {
    let address: URL
    var connection = Connection.direct
    /// Changes when there is something new to load.
    var refresh = 0
    let didLoad: (TrackedReport) -> Void
    /// The report as it was sent. It is the first message.
    @ViewBuilder let original: Original
    /// What the person added since, in this app’s own words.
    let added: (TrackedReport.Message) -> Added?
    @State private var report: TrackedReport?
    @State private var attempt = 0
    @State private var failure: String?

    // The receiver chose this address. It has to stay on this Mac.
    private var page: URL? {
        report?.page.flatMap(URL.init(string:)).flatMap { LocalReceiver.owns($0, at: address) ? $0 : nil }
    }

    /// Receivers write times for software.
    private func date(_ time: String?) -> Date? {
        guard let time else { return nil }
        return (try? Date.ISO8601FormatStyle().parse(time)) ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(time))
    }

    /// The team’s last message is a question until someone answers it.
    private func asks(_ report: TrackedReport, at index: Int) -> Bool {
        report.needsReply == true && index == (report.messages?.count ?? 0) - 1
    }

    var body: some View {
        if let report, report.status != nil || report.ref != nil {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let status = report.status {
                    Text(verbatim: status).fontWeight(.semibold)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(report.needsReply == true ? AnyShapeStyle(.orange.opacity(0.18)) : AnyShapeStyle(.tint.opacity(0.14)), in: Capsule())
                        .accessibilityLabel("Status: \(status)")
                }
                if let ref = report.ref { Text(verbatim: ref).foregroundStyle(.secondary) }
            }.font(.callout)
        }
        original
        Group {
            if let report {
                if let missing = report.missing, !missing.isEmpty {
                    Text(verbatim: "Files that haven’t arrived: \(missing.formatted())")
                }
                ForEach(Array((report.messages ?? []).enumerated()), id: \.offset) { index, message in
                    let question = message.isFromTeam && asks(report, at: index)
                    ThreadMessage(author: !message.isFromTeam ? "You" : question ? "Question" : "Reply", asks: question, date: date(message.time)) {
                        if let own = added(message) { own } else { Text(verbatim: message.text ?? "").font(.title3) }
                    }
                }
                if let page { Link("Open Report in Browser", destination: page) }
            } else if let failure {
                Text(failure)
                Button("Try Again") { attempt += 1 }
            } else {
                ProgressView("Loading report…").controlSize(.small)
            }
        }
        .task(id: [attempt, refresh]) {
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
