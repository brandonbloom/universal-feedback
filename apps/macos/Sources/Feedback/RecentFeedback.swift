import CryptoKit
import SwiftUI
import UFB

struct SentFeedback: Codable, Identifiable {
    let id: UUID
    let date: Date
    let subject: String?
    let message: String
    let files: [String]
    let port: String?

    init(_ manifest: Manifest, at date: Date = Date(), destination: URL? = nil) {
        port = destination?.port.map(String.init)
        id = manifest.id
        self.date = date
        subject = manifest.title
        message = manifest.message ?? ""
        files = manifest.artifacts.map(\.name)
    }

    var title: String {
        let text = (subject ?? (message.isEmpty ? files.first ?? "Files only" : message))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > 54 ? String(text.prefix(53)) + "…" : text
    }

    // Only import a local send whose exact message matches the Mac's delivery record.
    init?(verified manifest: Manifest, directory: URL, destination: URL? = nil) {
        let marker = directory.appendingPathComponent(manifest.id.uuidString.lowercased() + ".sha256")
        let expected = SHA256.hash(data: Data((manifest.message ?? "").utf8))
            .map { String(format: "%02x", $0) }.joined()
        guard let info = try? marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                               .fileSizeKey, .contentModificationDateKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == 64,
              let date = info.contentModificationDate, (try? Data(contentsOf: marker)) == Data(expected.utf8)
        else { return nil }
        self.init(manifest, at: date, destination: destination)
    }
}

@MainActor @Observable
final class HistorySelection {
    var entries: [SentFeedback] = [] {
        didSet {
            if selected == nil { selection = entries.first?.id }
        }
    }
    var selection: UUID?
    var failure = false
    var selected: SentFeedback? { entries.first { $0.id == selection } }
}

@MainActor
final class RecentFeedback: NSObject, NSWindowDelegate {
    private let file: URL
    private let menu = NSMenu(title: "Recent Feedback")
    private var detail: NSWindow?
    private(set) var content: HistoryView?
    private let history = HistorySelection()
    private(set) var entries: [SentFeedback] {
        get { history.entries }
        set { history.entries = newValue }
    }
    var isShowingDetail: Bool { detail?.isVisible == true }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("com.fulbloom.ufb.mac")) {
        file = directory.appendingPathComponent("recent.json")
        super.init()
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                entries = Array(try JSONDecoder().decode([SentFeedback].self, from: Data(contentsOf: file)).prefix(10))
            } catch { history.failure = true }
        }
        rebuild()
    }

    func install(in parent: NSMenu, composer: Composer, openDraft: @escaping () -> Void) {
        content = HistoryView(history: history, composer: composer, openDraft: openDraft)
        parent.addItem(withTitle: "Open…", action: #selector(openHistory), keyEquivalent: "o").target = self
        parent.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        composer.didSend = { [weak self, weak composer] manifest in
            self?.record(SentFeedback(manifest, destination: composer?.destination))
        }
    }

    func restore(from approval: Approval?) {
        guard let approval, !FileManager.default.fileExists(atPath: file.path),
              FileManager.default.fileExists(atPath: approval.directory.path) else { return }
        Task {
            let client = Client(base: approval.endpoint, transport: LocalTransport())
            guard let history = try? await client.history(),
                  !FileManager.default.fileExists(atPath: file.path) else { return }
            entries = Array(history.compactMap { report -> SentFeedback? in
                guard report.id == report.manifest.id, report.transfers.allSatisfy(\.complete) else { return nil }
                return SentFeedback(verified: report.manifest, directory: approval.directory, destination: approval.endpoint)
            }.sorted { $0.date > $1.date }.prefix(10))
            persist()
        }
    }

    func record(_ entry: SentFeedback) {
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(10))
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let temp = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temp) }
            let data = try JSONEncoder().encode(entries)
            guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]),
                  rename(temp.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            history.failure = false
        } catch { history.failure = true }
        rebuild()
    }

    private func rebuild() {
        menu.removeAllItems()
        if history.failure {
            menu.addItem(withTitle: "Local history unavailable", action: nil, keyEquivalent: "")
        }
        if entries.isEmpty && !history.failure {
            menu.addItem(withTitle: "No sent feedback", action: nil, keyEquivalent: "")
            return
        }
        for entry in entries {
            let item = menu.addItem(withTitle: entry.title, action: #selector(show(_:)), keyEquivalent: "")
            item.representedObject = entry.id
            item.toolTip = entry.date.formatted()
            item.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear Local History…", action: #selector(confirmClear), keyEquivalent: "").target = self
    }

    @objc private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "Clear recent feedback on this Mac?"
        alert.informativeText = "Sent reports at the receiver and the draft stay intact."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Clear Local History")
        if alert.runModal() == .alertSecondButtonReturn { clear() }
    }

    func clear() {
        detail?.close()
        detail = nil
        entries.removeAll()
        // Persist an empty index to prevent old sends from being imported again.
        persist()
    }

    @objc private func show(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, entries.contains(where: { $0.id == id }) else { return }
        history.selection = id
        openHistory()
    }

    func windowWillClose(_ notification: Notification) {
        detail = nil
    }

    @objc private func openHistory() {
        if detail == nil {
            guard let content else { return }
            let window = NSWindow(contentViewController: NSHostingController(rootView: content))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.title = "Universal Feedback"
            window.setContentSize(NSSize(width: 760, height: 460))
            window.center()
            detail = window
        }
        detail?.presentFeedbackWindow()
    }
}

struct HistoryView: View {
    @Bindable var history: HistorySelection
    @ObservedObject var composer: Composer
    let openDraft: () -> Void

    var actionTitle: String { composer.hasDraft ? "Resume Draft" : "Compose Feedback…" }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Sent feedback").font(.title2.bold())
                Spacer()
                Button(action: openDraft) {
                    Label(actionTitle, systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("n", modifiers: .command)
            }.padding(16)
            Divider()
            reports
        }
    }

    @ViewBuilder private var reports: some View {
        if history.entries.isEmpty {
            ContentUnavailableView(history.failure ? "Local history unavailable" : "No sent feedback",
                                   systemImage: "tray",
                                   description: Text("Up to ten recent reports appear here on this Mac."))
                .frame(minWidth: 580, minHeight: 300)
        } else {
            HSplitView {
                List(history.entries, selection: $history.selection) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: entry.title).lineLimit(2)
                        Text(entry.date.formatted()).font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
                .accessibilityLabel("Recent feedback")
                .frame(minWidth: 200, idealWidth: 255, maxWidth: 360)
                if let entry = history.selected {
                    SentFeedbackView(entry: entry, approval: composer.approval).id(entry.id)
                } else {
                    Text("Select a report").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }.frame(minWidth: 580, minHeight: 300)
        }
    }
}

struct SentFeedbackView: View {
    let entry: SentFeedback
    let approval: Approval?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let subject = entry.subject { Text(verbatim: subject).font(.headline) }
                Text(entry.date.formatted()).foregroundStyle(.secondary)
                Text(verbatim: entry.message.isEmpty ? "Files only" : entry.message)
                if let endpoint = entry.endpoint(approval: approval) {
                    ReportInspection(entry: entry, endpoint: endpoint)
                } else if !entry.files.isEmpty {
                    Divider()
                    Text("Attachments").bold()
                    Text(verbatim: entry.files.joined(separator: "\n"))
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).textSelection(.enabled)
        }.frame(minWidth: 320, minHeight: 200)
    }
}
