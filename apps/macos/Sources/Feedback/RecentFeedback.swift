import SwiftUI
import UFB
@_spi(Apps) import UFBUI

struct SentFeedback: Codable, Identifiable {
    let id: UUID
    let date: Date
    let subject: String?
    let message: String
    let files: [String]
    let email: String?
    /// The canonical address of another place that took it over, such as a repository.
    let address: URL?
    /// Where the receiver keeps the report, if it can show it again.
    var report: URL?
    /// How many replies the person has seen. Entries from before replies were tracked have none.
    var repliesRead: Int?

    /// What the person added later, by the reply’s ID.
    var replies: [SentReply]?

    init(_ reviewed: ReviewedDraft, at date: Date = Date(), delivery: Delivery? = nil, email: String? = nil, address: URL? = nil) {
        id = reviewed.report.id
        self.date = date
        subject = reviewed.draft.title?.value
        message = reviewed.draft.message
        files = reviewed.draft.files.map(\.info.name)
        report = delivery?.report
        self.email = email
        self.address = address
        repliesRead = 0
    }

    var title: String {
        let words = MessageDocument.words(message)
        let text = (subject ?? (words.isEmpty ? files.first ?? "Files only" : words))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > 54 ? String(text.prefix(53)) + "…" : text
    }

    /// The app or page that took it over, and who it was for.
    var handedTo: (way: Handover, name: String)? {
        if let email { return (.email, email) }
        guard let address, let match = DestinationPlugin.matches(address.absoluteString).first else { return nil }
        return match.handover.map { ($0, match.name) }
    }

    /// The report and everything added to it.
    var messages: [UUID] { [id] + (replies ?? []).map(\.id) }

    func reply(_ id: String?) -> SentReply? {
        guard let id = id.flatMap(UUID.init(uuidString:)) else { return nil }
        return replies?.first { $0.id == id }
    }
}

struct SentReply: Codable, Identifiable {
    let id: UUID
    let message: String
    let files: [String]
}

@MainActor @Observable
final class HistorySelection {
    var search = ""
    var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    var matches: [SentFeedback] {
        guard !query.isEmpty else { return entries }
        return entries.filter { entry in
            ([entry.subject ?? "", entry.message, entry.handedTo?.name ?? "", entry.id.uuidString] + entry.files)
                .contains { $0.localizedStandardContains(query) }
        }
    }
    var entries: [SentFeedback] = [] {
        didSet {
            if selected == nil { selection = entries.first?.id }
        }
    }
    /// Reports whose team waits for an answer.
    var questions: Set<UUID> = []
    var selection: UUID?
    /// The composer is in the pane beside the list, instead of a sent report.
    var writing = false
    /// Where else the draft is open. It can be edited in one place at a time.
    var elsewhere: DraftPlace?
    /// The reply to a sent report is open in Quick Feedback.
    var replyElsewhere = false
    /// Changes when an open report has something new, such as a sent reply.
    var refresh = 0
    var sent: SentStore?
    /// The files of the open report, by message.
    var copies: [UUID: SentFiles] = [:]
    var focusRequest = 0
    /// Called when someone sees what the receiver says about a report.
    var didRead: ((UUID, TrackedReport) -> Void)?
    var clear: (() -> Void)?
    var failure = false
    var selected: SentFeedback? { entries.first { $0.id == selection } }

    func show(_ report: UUID) {
        writing = false
        selection = report
    }
}

enum DraftPlace { case window, quick }

/// What the feedback window can do with the draft beyond editing it.
struct DraftActions {
    /// Opens the draft’s own window, or brings the place it is in forward.
    var popOut: () -> Void = {}
    var bringBack: () -> Void = {}
    var compact: () -> Void = {}
    var settings: () -> Void = {}
}

@MainActor
final class RecentFeedback: NSObject, NSWindowDelegate {
    private let file: URL
    private let sent: SentStore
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
        didSet {
            guard waiting != oldValue else { return }
            history.questions = Set(waiting.filter { $0.question != nil }.map(\.id))
            didChange?()
        }
    }
    /// When a tracker elsewhere and GitHub were last asked about replies.
    var checkedElsewhere = Date.distantPast
    var didChange: (() -> Void)?
    /// Called when the window closes with the draft in it.
    var didStopWriting: (() -> Void)?
    var isWriting: Bool { detail?.isVisible == true && history.writing && history.elsewhere == nil }
    var github: GitHubAccount { content?.composer.github ?? Self.nobody }
    private static let nobody = GitHubAccount()
    /// Set before `install` to let people add to sent reports.
    var replying: Replying?
    var replyElsewhere: Bool {
        get { history.replyElsewhere }
        set { if history.replyElsewhere != newValue { history.replyElsewhere = newValue } }
    }
    var hasSheet: Bool { detail?.attachedSheet != nil }
    var elsewhere: DraftPlace? {
        get { history.elsewhere }
        set { if history.elsewhere != newValue { history.elsewhere = newValue } }
    }

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("com.fulbloom.ufb.mac")) {
        file = directory.appendingPathComponent("recent.json")
        sent = SentStore(directory: directory.appendingPathComponent("Sent"))
        super.init()
        history.sent = sent
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                entries = Array(try JSONDecoder().decode([SentFeedback].self, from: Data(contentsOf: file)).prefix(10))
            } catch { history.failure = true }
        }
        history.didRead = { [weak self] id, report in self?.noteReplies(report, to: id, read: true) }
        history.clear = { [weak self] in self?.confirmClear() }
        rebuild()
    }

    func install(in parent: NSMenu, composer: Composer, actions: DraftActions) {
        content = HistoryView(history: history, composer: composer, replying: replying, actions: actions,
                              connection: composer.tracker?.connection ?? .direct)
        prune()
        parent.addItem(withTitle: "Show All Feedback", action: #selector(openHistory), keyEquivalent: "o").target = self
        parent.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        composer.didSend = { [weak self, weak composer] reviewed, delivery in
            // History would keep an unfixed problem in the open.
            guard !reviewed.draft.security else { return }
            self?.record(SentFeedback(reviewed, delivery: delivery, email: composer?.email, address: composer?.external?.url))
            self?.keep(reviewed)
            // Without an address for replies there is nowhere to add it later.
            guard delivery?.report != nil, let store = self?.replying?.leftOut, let items = composer?.leftOut, !items.isEmpty else { return }
            Task {
                try? await store.keep(items, for: reviewed.report.id)
                self?.history.refresh += 1
            }
        }
    }

    /// Destinations from before this Mac remembered them.
    func fill(_ choices: Choices) {
        for entry in entries.reversed() {
            if let email = entry.email { choices.record(KnownDestination.id(email: email), name: email, at: entry.date) }
        }
    }

    func record(_ entry: SentFeedback) {
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(10))
        if history.writing { history.show(entry.id) }
        waiting.removeAll { reply in !entries.contains { $0.id == reply.id } }
        persist()
        prune()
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

    /// The reply is with the team now.
    func replied(to id: UUID, _ reviewed: ReviewedDraft) {
        waiting.removeAll { $0.id == id }
        if let index = entries.firstIndex(where: { $0.id == id }) {
            let reply = SentReply(id: reviewed.report.id, message: reviewed.draft.message, files: reviewed.draft.files.map(\.info.name))
            entries[index].replies = (entries[index].replies ?? []).filter { $0.id != reply.id } + [reply]
            persist()
        }
        keep(reviewed)
        Task {
            try? await replying?.leftOut.remove(reviewed.draft, from: id)
            history.refresh += 1
        }
    }

    /// The report can show its pictures and files later.
    private func keep(_ reviewed: ReviewedDraft) {
        Task {
            try? await sent.keep(reviewed.draft, for: reviewed.report.id)
            history.refresh += 1
        }
    }

    /// Files go away with their report. Unsent items also go after a month.
    func prune() {
        let reports = Set(entries.map(\.id)), messages = Set(entries.flatMap(\.messages))
        Task {
            try? await sent.prune(keeping: messages)
            try? await replying?.leftOut.prune(keeping: reports)
        }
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
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "Clear recent feedback on this Mac?"
        alert.informativeText = "Sent reports at the receiver, saved drafts and destinations stay intact."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Clear Local History")
        if alert.runModal() == .alertSecondButtonReturn { clear() }
    }

    func clear() {
        detail?.close()
        detail = nil
        entries.removeAll()
        waiting = []
        prune()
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
        history.show(id)
        present()
    }

    func restoreMinimizedWindow() {
        if let detail, detail.isMiniaturized { detail.presentHistoryWindow() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let detail else { return }
        let writing = isWriting
        FeedbackAppPolicy.close(detail)
        detail.setFrameAutosaveName("") // The next window takes the name.
        self.detail = nil
        history.writing = false
        history.copies = [:]
        if writing { didStopWriting?() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        history.focusRequest += 1
    }

    @objc func openHistory() {
        if detail == nil, let composer = content?.composer {
            history.writing = composer.hasDraft
            if composer.hasDraft { composer.cursor.focus = composer.cursor.position ?? MessagePosition(offset: .max) }
        }
        present()
    }

    private func present() {
        guard let content else { return }
        Task { await content.composer.refreshDrafts() }
        if detail == nil {
            let window = NSWindow(feedback: content, title: "Feedback", size: .feedbackWindow, name: "Feedback")
            window.delegate = self
            detail = window
        }
        if detail?.isKeyWindow == true { history.focusRequest += 1 }
        detail?.presentHistoryWindow()
    }
}

struct HistoryView: View {
    @Bindable var history: HistorySelection
    @ObservedObject var composer: Composer
    var replying: Replying?
    var actions = DraftActions()
    var connection = Connection.direct

    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var pendingDeletion: DraftEntry?
    @State private var working = false
    @State private var failure: String?

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 360)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 720, minHeight: 420)
        .toolbar { tools }
        .onKeyPress(keys: ["f"]) { key in
            guard key.modifiers == .command else { return .ignored }
            searchFocused = true
            return .handled
        }
        .onKeyPress(keys: ["v"]) { key in
            // The reply takes files while the list has the keyboard.
            guard key.modifiers == .command, !history.writing, !searchFocused, let reply = replying?.composer,
                  !history.replyElsewhere, reply.question?.report == history.selection else { return .ignored }
            return reply.pasteFiles(from: .general) ? .handled : .ignored
        }
        .alert(item: $pendingDeletion) { entry in
            Alert(title: Text("Delete this draft?"),
                  message: Text("“\(entry.title)” and its draft attachments will be removed from this Mac. This cannot be undone."),
                  primaryButton: .destructive(Text("Delete Draft")) {
                      perform("Couldn’t delete the draft.") {
                          let shown = composer.localID == entry.id
                          guard await composer.deleteDraft(entry.id) else { return false }
                          if shown { history.writing = false }
                          return true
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

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if working { ProgressView().controlSize(.small) }
            if history.writing, history.elsewhere == nil {
                Group {
                    Button("Quick Feedback", systemImage: "arrow.down.right.and.arrow.up.left", action: actions.compact)
                        .help("Continue in Quick Feedback")
                    Button("Open in a Window", systemImage: "macwindow.on.rectangle", action: actions.popOut)
                        .help("Continue in its own window")
                }
                .disabled(composer.capture.active || composer.busy)
            }
            Button { startFresh() } label: {
                Label("New Feedback", systemImage: "square.and.pencil").labelStyle(.titleAndIcon)
            }
            .keyboardShortcut("n", modifiers: .command)
            .help("New Feedback (⌘N)")
            .disabled(working || composer.busy)
        }
    }

    private var sidebar: some View {
        let drafts = composer.draftEntries.filter { $0.matches(history.query) }
        let asking = history.matches.filter { history.questions.contains($0.id) }
        let sent = history.matches.filter { !history.questions.contains($0.id) }
        return List(selection: row) {
            if !asking.isEmpty {
                Section("Needs Your Reply") {
                    ForEach(asking) { SentRow(entry: $0).tag($0.id) }
                }
            }
            if !drafts.isEmpty {
                Section("Drafts") {
                    ForEach(drafts) { entry in
                        // While it shows beside the list, the selection says which one it is.
                        DraftRow(entry: entry, current: composer.localID == entry.id && !history.writing) { pendingDeletion = entry }
                            .disabled(working || composer.busy)
                            .tag(entry.id)
                    }
                }
            }
            Section {
                if sent.isEmpty, asking.isEmpty {
                    Text(history.failure ? "Local history unavailable" : history.query.isEmpty ? "Nothing sent yet" : "No matching reports")
                        .foregroundStyle(.secondary).selectionDisabled()
                }
                ForEach(sent) { SentRow(entry: $0).tag($0.id) }
            } header: {
                HStack {
                    Text("Sent")
                    Spacer()
                    if !history.entries.isEmpty {
                        Button("Clear…") { history.clear?() }
                            .buttonStyle(.borderless).font(.caption).padding(.trailing, 8)
                            .help("Clear the list of sent feedback on this Mac")
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Drafts and sent feedback")
        .focused($listFocused)
        .onChange(of: history.focusRequest, initial: true) { if !history.writing { listFocused = true } }
        .safeAreaInset(edge: .top, spacing: 0) { searchField }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search feedback", text: $history.search)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onKeyPress(.escape) {
                    history.search = ""
                    listFocused = true
                    return .handled
                }
            if !history.search.isEmpty {
                Button { history.search = "" } label: {
                    Label("Clear search", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8).frame(height: 28)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    /// The selected row. What someone is writing has none until it is saved.
    private var row: Binding<UUID?> {
        Binding(get: { history.writing ? composer.localID : history.selection }, set: { id in
            guard let id else { return }
            if composer.draftEntries.contains(where: { $0.id == id }) { open(id) } else { history.show(id) }
        })
    }

    private func open(_ id: UUID) {
        guard id != composer.localID else { return history.writing = true }
        guard history.elsewhere != .quick else { return actions.popOut() }
        perform("Couldn’t open the draft.") {
            guard await composer.openDraft(id) else { return false }
            composer.cursor.focus = nil // The arrow keys can go on through the list.
            history.writing = true
            // One draft is open at a time, and this one is here now.
            if history.elsewhere == .window { actions.bringBack() }
            return true
        }
    }

    private func startFresh() {
        guard history.elsewhere != .quick else { return actions.popOut() }
        perform("Couldn’t start a new draft.") {
            guard await composer.newDraft(suggestCapture: false) else { return false }
            history.writing = true
            if history.elsewhere == .window { actions.bringBack() }
            composer.didStartDraft?()
            return true
        }
    }

    private func perform(_ error: String,
                         action: @escaping @MainActor () async -> Bool) {
        guard !working, !composer.busy else { return }
        working = true
        Task { @MainActor in
            defer { working = false }
            if await !action() { failure = error }
            await composer.refreshDrafts()
        }
    }

    @ViewBuilder private var detail: some View {
        if !history.writing {
            reports
        } else if let place = history.elsewhere {
            ContentUnavailableView {
                Label(place == .window ? "This draft is in its own window" : "This draft is in Quick Feedback",
                      systemImage: place == .window ? "macwindow" : "bolt")
            } actions: {
                Button("Show Draft", action: actions.popOut)
                if place == .window { Button("Edit Here", action: actions.bringBack) }
            }
        } else {
            Editor(model: composer, connection: connection, settings: actions.settings, showsTools: false) {
                if !composer.hasDraft { history.writing = false }
            }
        }
    }

    private struct Shown: Equatable {
        let report: UUID
        let refresh: Int
    }

    @ViewBuilder private var reports: some View {
        if history.entries.isEmpty {
            ContentUnavailableView(history.failure ? "Local history unavailable" : "Nothing sent yet",
                                   systemImage: history.failure ? "exclamationmark.triangle" : "paperplane")
                .frame(minWidth: 320)
        } else if let entry = history.selected, history.matches.contains(where: { $0.id == entry.id }) {
            SentFeedbackView(entry: entry, copies: history.copies, connection: connection, github: composer.github, replying: replying, replyElsewhere: history.replyElsewhere,
                             refresh: history.refresh, didRead: history.didRead).id(entry.id)
                .task(id: Shown(report: entry.id, refresh: history.refresh)) {
                    guard let found = await history.sent?.files(for: entry.messages), !Task.isCancelled else { return }
                    history.copies = found
                }
        } else {
            ContentUnavailableView("Select a report", systemImage: "text.bubble")
        }
    }
}

/// A sent report in the list: what it was about, where it went and when.
private struct SentRow: View {
    let entry: SentFeedback

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry.title).fontWeight(.medium).lineLimit(1)
            HStack(spacing: 5) {
                if let name = entry.handedTo?.name {
                    Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: "·")
                }
                Text(verbatim: entry.date.brief).layoutPriority(1)
                if !entry.files.isEmpty { FileCount(count: entry.files.count) }
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(.vertical, 4)
    }
}

/// A draft in the list. Delete shows up under the pointer, and is always in the menu.
private struct DraftRow: View {
    let entry: DraftEntry
    let current: Bool
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.title).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 5) {
                    if entry.retry { Text("Unconfirmed").foregroundStyle(.orange).fontWeight(.medium) }
                    if current { Text("Current").foregroundStyle(.secondary).fontWeight(.medium) }
                    Text(verbatim: entry.modified.brief).foregroundStyle(.secondary)
                    if entry.fileCount > 0 { FileCount(count: entry.fileCount).foregroundStyle(.secondary) }
                }.font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Delete draft “\(entry.title)”", systemImage: "trash", role: .destructive, action: delete)
                .quietIcon()
                .help("Delete draft…")
                .opacity(hovering ? 1 : 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Delete Draft…", role: .destructive, action: delete)
        }
    }
}

private struct FileCount: View {
    let count: Int

    var body: some View {
        // As text, the paperclip follows the row’s color when it is selected.
        Text("\(Image(systemName: "paperclip"))\u{2009}\(count)").monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Attachments: \(count)")
    }
}

extension Date {
    /// The time for today, and the day for anything older.
    var brief: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return formatted(calendar.isDate(self, equalTo: Date(), toGranularity: .year) ? day : day.year())
    }
}

struct SentFeedbackView: View {
    let entry: SentFeedback
    /// The files of the report and its replies, by message.
    var copies: [UUID: SentFiles] = [:]
    var connection = Connection.direct
    let github: GitHubAccount
    var replying: Replying?
    /// The reply is in Quick Feedback. It can be edited in one place at a time.
    var replyElsewhere = false
    /// Changes after a reply is sent.
    var refresh = 0
    var didRead: ((UUID, TrackedReport) -> Void)?
    /// Whether the receiver still takes replies to this report.
    @State private var open = false
    @State private var leftOut: LeftOut?

    var body: some View {
        if let replying, let address = entry.report, replying.composer.follows(address) {
            ReplyOpener(model: replying.composer, entry: entry, address: address, store: replying.store, elsewhere: replyElsewhere) { ready in
                thread(reply: replying, ready: open && ready)
            }
            .task(id: refresh) { leftOut = await replying.leftOut.items(for: entry.id) }
        } else { thread(reply: nil) }
    }

    /// Sending clears the reply for a moment. Only the box goes away then. Replacing the whole
    /// report would load it again and lose the place someone scrolled to.
    @ViewBuilder private func thread(reply: Replying?, ready: Bool = false) -> some View {
        let scroll = SteadyScroll {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    if let subject = entry.subject { Text(verbatim: subject).font(.title2.weight(.semibold)) }
                    if let (way, name) = entry.handedTo { Text(verbatim: way.past(name, confirmed: entry.report != nil)).font(.callout).foregroundStyle(.secondary) }
                    else { ReportReference(id: entry.id).font(.callout).foregroundStyle(.secondary) }
                }
                if let report = entry.report {
                    ReportStatus(address: report, connection: connection, github: github, refresh: refresh, didLoad: {
                        open = true
                        didRead?(entry.id, $0)
                    }) {
                        original
                    } added: { message in
                        entry.reply(message.id).map { content($0.message, files: $0.files, id: $0.id) }
                    }.id(report)
                } else {
                    original
                }
                if let reply, ready { ReplyMessage(model: reply.composer) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22).textSelection(.enabled)
        }.frame(minWidth: 320, minHeight: 200)
        if let reply {
            scroll
                .bottomControls {
                    if open, !replyElsewhere {
                        ReplyControls(model: reply.composer, leftOut: leftOut, connection: connection) {
                            leftOut = nil
                            Task { try? await reply.leftOut.keep(LeftOut(), for: entry.id) }
                        }
                        .disabled(!ready)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                    }
                }
                .dropDestination(for: URL.self) { files, _ in ready && reply.composer.attach(files) } isTargeted: {
                    reply.composer.receivingFiles = $0 && ready
                }
                .overlay { ReplyDropHint(model: reply.composer) }
        } else { scroll }
    }

    private var original: some View {
        ThreadMessage(author: "You", date: entry.date) { content(entry.message, files: entry.files, id: entry.id) }
    }

    private func content(_ message: String, files: [String], id: UUID) -> SentMessage {
        SentMessage(message: message, names: files, sent: copies[id])
    }
}

private struct ReplyDropHint: View {
    @ObservedObject var model: Composer
    var body: some View { if model.receivingFiles { DropHint(text: "Drop to add to your reply") } }
}

/// Puts the right reply in the composer, once the last one is saved or sent.
private struct ReplyOpener<Content: View>: View {
    @ObservedObject var model: Composer
    let entry: SentFeedback
    let address: URL
    let store: DraftStore
    let elsewhere: Bool
    @ViewBuilder let content: (_ ready: Bool) -> Content

    private struct Moment: Equatable {
        let busy, elsewhere: Bool
        let report: UUID?
    }

    var body: some View {
        content(!elsewhere && model.question?.report == entry.id)
            .onChange(of: Moment(busy: model.busy || model.capture.active, elsewhere: elsewhere, report: model.question?.report), initial: true) {
                // An error stays put. Trying again right away would not end.
                guard !model.busy, !model.capture.active, !elsewhere, model.question?.report != entry.id, model.draftError == nil else { return }
                let question = Question(report: entry.id, address: address, title: entry.title, text: "")
                Task { await model.openAnswer(to: question, in: store, focusing: false) }
            }
    }
}
