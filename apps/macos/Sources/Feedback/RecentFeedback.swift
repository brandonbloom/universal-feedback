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
    let email: String?

    init(_ manifest: Manifest, at date: Date = Date(), destination: URL? = nil, email: String? = nil) {
        port = destination?.port.map(String.init)
        self.email = email
        id = manifest.id
        self.date = date
        subject = manifest.subject
        message = manifest.message ?? ""
        files = manifest.artifacts.map(\.name)
    }

    var title: String {
        let words = MessageDocument.words(message)
        let text = (subject ?? (words.isEmpty ? files.first ?? "Files only" : words))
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
    var search = ""
    var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    var matches: [SentFeedback] {
        guard !query.isEmpty else { return entries }
        return entries.filter { entry in
            ([entry.subject ?? "", entry.message, entry.email ?? "", entry.id.uuidString] + entry.files)
                .contains { $0.localizedStandardContains(query) }
        }
    }
    var entries: [SentFeedback] = [] {
        didSet {
            if selected == nil { selection = entries.first?.id }
        }
    }
    var selection: UUID?
    var focusRequest = 0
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
            self?.record(SentFeedback(manifest, destination: composer?.destination, email: composer?.email))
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
        alert.informativeText = "Sent reports at the receiver and saved drafts stay intact."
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
        history.search = ""
        history.selection = id
        openHistory()
    }

    func restoreMinimizedWindow() {
        if let detail, detail.isMiniaturized { detail.presentHistoryWindow() }
    }

    func windowWillClose(_ notification: Notification) {
        if let detail { FeedbackAppPolicy.close(detail) }
        detail = nil
    }

    func windowDidBecomeKey(_ notification: Notification) {
        history.focusRequest += 1
    }

    @objc private func openHistory() {
        guard let content else { return }
        Task { await content.composer.refreshDrafts() }
        if detail == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: content))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.title = "Universal Feedback"
            window.setContentSize(NSSize(width: 760, height: 460))
            window.center()
            detail = window
        }
        if detail?.isKeyWindow == true { history.focusRequest += 1 }
        detail?.presentHistoryWindow()
    }
}

struct HistoryView: View {
    @Bindable var history: HistorySelection
    @ObservedObject var composer: Composer
    let openDraft: () -> Void

    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var pendingDeletion: DraftEntry?
    @State private var working = false
    @State private var failure: String?

    var actionTitle: String { composer.hasDraft ? "Resume Draft" : "Compose Feedback…" }

    var body: some View {
        let drafts = composer.draftEntries.filter { $0.matches(history.query) }
        let sent = history.matches
        VStack(spacing: 0) {
            HStack {
                Text("Feedback").font(.title2.bold())
                TextField("Search feedback", text: $history.search)
                    .focused($searchFocused)
                    .frame(maxWidth: 220)
                    .onKeyPress(.escape) {
                        history.search = ""
                        listFocused = true
                        return .handled
                    }
                if !history.search.isEmpty {
                    Button { history.search = "" } label: {
                        Label("Clear search", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                    }.buttonStyle(.plain)
                }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                if composer.hasDraft {
                    Button("New Draft…") { startFresh() }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                }
                Button {
                    if composer.hasDraft { openDraft() } else { startFresh() }
                } label: {
                    Label(actionTitle, systemImage: "square.and.pencil")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("n", modifiers: .command)
            }
            .disabled(working || composer.busy)
            .padding(16)
            Divider()
            HSplitView {
                List(selection: $history.selection) {
                    Section("Drafts") {
                        if drafts.isEmpty {
                            Text(history.query.isEmpty ? "No saved drafts" : "No matching drafts").foregroundStyle(.secondary).selectionDisabled()
                        }
                        ForEach(drafts) { entry in
                            draftRow(entry).selectionDisabled()
                        }
                    }
                    Section("Sent feedback") {
                        if sent.isEmpty {
                            Text(history.failure ? "Local history unavailable" : history.query.isEmpty ? "No sent feedback" : "No matching reports")
                                .foregroundStyle(.secondary).selectionDisabled()
                        }
                        ForEach(sent) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: entry.title).lineLimit(2)
                                Text(entry.date.formatted()).font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 4).tag(entry.id)
                        }
                    }
                }
                .accessibilityLabel("Drafts and sent feedback")
                .focused($listFocused)
                .onChange(of: history.focusRequest, initial: true) { listFocused = true }
                .frame(minWidth: 220, idealWidth: 265, maxWidth: 360)
                reports
            }.frame(minWidth: 580, minHeight: 300)
        }
        .onKeyPress(keys: ["f"]) { key in
            guard key.modifiers == .command else { return .ignored }
            searchFocused = true
            return .handled
        }
        .alert(item: $pendingDeletion) { entry in
            Alert(title: Text("Delete this draft?"),
                  message: Text("“\(entry.title)” and its draft attachments will be removed from this Mac. This cannot be undone."),
                  primaryButton: .destructive(Text("Delete Draft")) {
                      perform("Couldn’t delete the draft.", showComposer: false) {
                          await composer.deleteDraft(entry.id)
                      }
                  },
                  secondaryButton: .cancel())
        }
        .alert("Draft unavailable", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func draftRow(_ entry: DraftEntry) -> some View {
        let current = composer.localID == entry.id
        return HStack {
            Button {
                perform("Couldn’t open the draft.") { await composer.openDraft(entry.id) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: entry.title).font(.body).lineLimit(2)
                    Text(entry.modified.formatted()).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        if current { Text("Current").bold() }
                        if entry.retry { Text("Retry").foregroundStyle(.orange) }
                        if entry.fileCount > 0 {
                            Label("\(entry.fileCount)", systemImage: "paperclip")
                                .accessibilityLabel("Attachments: \(entry.fileCount)")
                        }
                    }
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open draft")
            Button(role: .destructive) { pendingDeletion = entry } label: {
                Label("Delete draft “\(entry.title)”", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help("Delete draft…")
        }
        .disabled(working || composer.busy)
        .padding(.vertical, 4)
    }

    private func startFresh() {
        perform("Couldn’t start a new draft.") { await composer.newDraft() }
    }

    private func perform(_ error: String, showComposer: Bool = true,
                         action: @escaping @MainActor () async -> Bool) {
        guard !working, !composer.busy else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            if await action() {
                if showComposer { openDraft() }
            } else {
                failure = error
            }
            await composer.refreshDrafts()
        }
    }

    @ViewBuilder private var reports: some View {
        if history.entries.isEmpty {
            ContentUnavailableView(history.failure ? "Local history unavailable" : "No sent feedback",
                                   systemImage: "tray",
                                   description: Text("Up to ten recent reports appear here on this Mac."))
                .frame(minWidth: 320)
        } else if let entry = history.selected, history.matches.contains(where: { $0.id == entry.id }) {
            SentFeedbackView(entry: entry, approval: composer.approval).id(entry.id)
        } else {
            Text("Select a report").foregroundStyle(.secondary).frame(maxWidth: .infinity)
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
                if let email = entry.email { Text(verbatim: "To \(email)") } else { ReportReference(id: entry.id) }
                Text(verbatim: entry.message.isEmpty ? "Files only" : MessageDocument.summary(entry.message))
                if let endpoint = entry.endpoint(approval: approval) {
                    ReportInspection(entry: entry, endpoint: endpoint).id(endpoint)
                } else if !entry.files.isEmpty {
                    Divider()
                    Text("Attachments").bold()
                    Text(verbatim: entry.files.joined(separator: "\n"))
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).textSelection(.enabled)
        }.frame(minWidth: 320, minHeight: 200)
    }
}
