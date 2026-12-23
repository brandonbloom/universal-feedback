import SwiftUI
import UFB

struct SentFeedback: Codable, Identifiable {
    let id: UUID
    let date: Date
    let subject: String?
    let message: String
    let files: [String]
    let email: String?
    /// Where the receiver keeps the report, if it can show it again.
    let report: URL?
    /// How many replies the person has seen. Entries from before replies were tracked have none.
    var repliesRead: Int?

    init(_ reviewed: ReviewedDraft, at date: Date = Date(), delivery: Delivery? = nil, email: String? = nil) {
        id = reviewed.report.id
        self.date = date
        subject = reviewed.draft.title?.value
        message = reviewed.draft.message
        files = reviewed.draft.files.map(\.info.name)
        report = delivery?.report
        self.email = email
        repliesRead = 0
    }

    var title: String {
        let words = MessageDocument.words(message)
        let text = (subject ?? (words.isEmpty ? files.first ?? "Files only" : words))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > 54 ? String(text.prefix(53)) + "…" : text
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
    /// Called when someone sees what the receiver says about a report.
    var didRead: ((UUID, TrackedReport) -> Void)?
    var clear: (() -> Void)?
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
    /// Questions first, then replies nobody has read.
    private(set) var waiting: [WaitingReply] = [] {
        didSet { if waiting != oldValue { didChange?() } }
    }
    var didChange: (() -> Void)?
    var isShowingDetail: Bool { detail?.isVisible == true }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("com.fulbloom.ufb.mac")) {
        file = directory.appendingPathComponent("recent.json")
        super.init()
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                entries = Array(try JSONDecoder().decode([SentFeedback].self, from: Data(contentsOf: file)).prefix(10))
            } catch { history.failure = true }
        }
        history.didRead = { [weak self] id, report in self?.noteReplies(report, to: id, read: true) }
        history.clear = { [weak self] in self?.confirmClear() }
        rebuild()
    }

    func install(in parent: NSMenu, composer: Composer, openDraft: @escaping () -> Void) {
        content = HistoryView(history: history, composer: composer, openDraft: openDraft)
        parent.addItem(withTitle: "Show All Feedback", action: #selector(openHistory), keyEquivalent: "o").target = self
        parent.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        composer.recentAddresses = { [weak self] in self?.entries.compactMap(\.email) ?? [] }
        composer.didSend = { [weak self, weak composer] reviewed, delivery in
            // History would keep an unfixed problem in the open.
            guard !reviewed.draft.security else { return }
            self?.record(SentFeedback(reviewed, delivery: delivery, email: composer?.email))
        }
    }

    func record(_ entry: SentFeedback) {
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(10))
        waiting.removeAll { reply in !entries.contains { $0.id == reply.id } }
        persist()
    }

    func noteReplies(_ tracked: TrackedReport, to id: UUID, read: Bool = false) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let count = (tracked.messages ?? []).filter(\.isFromTeam).count
        if entries[index].repliesRead == nil || read && entries[index].repliesRead != count {
            entries[index].repliesRead = count
            persist()
        }
        let others = waiting.filter { $0.id != id }
        let all = others + [WaitingReply(tracked, about: entries[index])].compactMap { $0 }
        let order = entries.map(\.id)
        waiting = all.sorted {
            if ($0.question != nil) != ($1.question != nil) { return $0.question != nil }
            return order.firstIndex(of: $0.id) ?? 0 < order.firstIndex(of: $1.id) ?? 0
        }
    }

    /// The answer is with the team now.
    func answered(_ id: UUID) { waiting.removeAll { $0.id == id } }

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
    }

    private func confirmClear() {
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
        waiting = []
        // Persist an empty index to prevent old sends from being imported again.
        persist()
    }

    @objc private func show(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        open(report: id)
    }

    func open(report id: UUID) {
        guard entries.contains(where: { $0.id == id }) else { return }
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

    @objc func openHistory() {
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

    var actionTitle: String { composer.hasDraft ? "Resume Draft" : "New Feedback…" }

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
                    Section {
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
                    } header: {
                        HStack {
                            Text("Sent feedback")
                            Spacer()
                            if !history.entries.isEmpty {
                                Button("Clear…") { history.clear?() }
                                    .buttonStyle(.borderless).font(.caption)
                                    .help("Clear the list of sent feedback on this Mac")
                            }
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
            SentFeedbackView(entry: entry, didRead: history.didRead).id(entry.id)
        } else {
            Text("Select a report").foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }
}

struct SentFeedbackView: View {
    let entry: SentFeedback
    var didRead: ((UUID, TrackedReport) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let subject = entry.subject { Text(verbatim: subject).font(.headline) }
                Text(entry.date.formatted()).foregroundStyle(.secondary)
                if let email = entry.email { Text(verbatim: "To \(email)") } else { ReportReference(id: entry.id) }
                Text(verbatim: entry.message.isEmpty ? "Files only" : MessageDocument.summary(entry.message))
                if !entry.files.isEmpty {
                    Divider()
                    Text("Attachments").bold()
                    Text(verbatim: entry.files.joined(separator: "\n"))
                }
                if let report = entry.report {
                    ReportStatus(address: report, didLoad: { didRead?(entry.id, $0) }) { tracked in
                        if let question = WaitingReply(tracked, about: entry)?.question {
                            Button("Answer…") { MenuAgent.running?.answer(question) }
                        }
                    }.id(report)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).textSelection(.enabled)
        }.frame(minWidth: 320, minHeight: 200)
    }
}
