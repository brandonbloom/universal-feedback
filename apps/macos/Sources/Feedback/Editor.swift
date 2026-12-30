import Combine
import SwiftUI
import UFB
import UFBCommands
@_spi(Apps) import UFBUI

@MainActor
final class Composer: DraftHost {
    @Published var localID = UUID()
    @Published var draftEntries: [DraftEntry] = []
    @Published var draftError: String?
    var library: DraftLibrary?
    var autosave: Task<Void, Never>?
    var revision = 0
    var replacingDraft = false
    var needsSave = false
    /// When the draft last changed or opened.
    var activity = Date()
    /// The draft that is still active while a new, empty one is open.
    var setAside: UUID?
    /// The sent report that this draft adds to.
    @Published var question: Question?

    @Published var draft = Draft() {
        didSet {
            removals.follow(oldValue.message, draft.message)
            draftChanged()
        }
    }
    /// What the marks in the message replaced.
    var removals = Removals()
    /// Passwords and keys that the person chose to keep in this draft.
    @Published var keptSecrets: Set<String> = []
    /// Destinations and rules. Each composer in the app shares one.
    var choices = Choices()
    @Published var suggestion: SelectedApp? {
        didSet { dismissedApp = false }
    }
    /// The person waved the app away. They can still add it by name.
    @Published var dismissedApp = false
    /// Setting it decides for this draft, whatever the rule says.
    var includesAppDetails: Bool {
        get { includedApp != nil }
        set {
            draft.app = newValue ? suggestion : nil
            dismissedApp = !newValue
        }
    }

    // Start in the message. AppKit otherwise picks the first control when Keyboard Navigation is on.
    let cursor = MessageCursor(focus: MessagePosition())

    // One picture continues the story where the person is writing. Several at once make a gallery.
    func place(_ files: [Evidence]) {
        guard files.count == 1 else { return }
        cursor.focus = draft.place(files[0], at: cursor.position)
    }

    func remove(_ file: Evidence) {
        draft.remove(file.id)
        if file.id == capture.suggestion?.id { capture.dismissSuggestion() }
    }

    @Published var report: ReviewedDraft?
    /// What the draft still offered when it was sent.
    private(set) var leftOut: LeftOut?
    var launchPort: String?
    var approval: Approval?
    var didStartDraft: (() -> Void)?
    /// Not called for a report that might not have arrived. An email has no delivery.
    var didSend: ((ReviewedDraft, Delivery?) -> Void)?
    var approvesMessage: Bool {
        guard let approval else { return false }
        return receiver == approval.endpoint
    }

    @Published var port = "" {
        didSet {
            if !replacingDraft, hasDraft, draft.originalPort == nil, LocalReceiver.endpoint(port: oldValue) != nil {
                draft.originalPort = oldValue
            }
            draftChanged()
        }
    }
    var tracker: Tracker?
    /// Whether the draft goes to the tracker, unless something else is in To.
    @Published var usesTracker = false { didSet { draftChanged() } }
    /// The person went to the browser to link this Mac.
    var linking = false
    /// The address for an ordinary email. Set, it replaces the receiver.
    @Published var email: String? {
        didSet {
            draftChanged()
        }
    }
    /// Who is signed in to GitHub on this Mac. Each composer in the app shares one.
    var github = GitHubAccount() { didSet { followAccount() } }
    private var accountChanges: AnyCancellable?
    /// The person would rather finish this issue on GitHub’s page.
    @Published var usesBrowser = false
    var plugins = DestinationPlugin.macPlugins
    /// A place that another app or page takes the report to, or that this app can’t send to.
    @Published var external: DestinationMatch? { didSet { draftChanged() } }
    /// What the person typed after “To” while it isn’t a destination yet. Nothing can be sent until it is.
    @Published var unfinished: String? { didSet { draftChanged() } }
    /// What a site answered, and the text it was asked about.
    @Published var foundSecurity: FoundSecurity?
    @Published var searchingSecurity = false
    /// Stand-ins for the real apps and pages, for tests and samples.
    var takers: [Handover: any Taker] = [:]
    @Published var busy = false
    /// Someone is dragging files over the message.
    @Published var receivingFiles = false
    @Published var status = "" {
        didSet { statusDetail = nil }
    }
    /// What the receiver said in its own terms, for someone who looks closer. Set it after `status`.
    @Published private(set) var statusDetail: String?
    @Published var receipt: Delivery?
    @Published var sent = false
    @Published var destination: URL? { didSet { draftChanged() } }
    @Published var sendChecks: LocalSendChecks?

    let capture = CaptureSession()
    var titles = TitleSuggestions()

    private func followAccount() {
        accountChanges = github.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    func suggestTitle(whileBusy: Bool = false) async {
        let id = localID
        let message = draft.message
        guard (!busy || whileBusy), question == nil, draft.title == nil, report == nil,
              let title = await titles.suggestion(for: MessageDocument.words(message)),
              !Task.isCancelled, (!busy || whileBusy), id == localID, draft.title == nil, report == nil, draft.message == message else { return }
        draft.title = title
    }

    func reset() {
        replacingDraft = true
        defer { replacingDraft = false }
        revision += 1
        autosave?.cancel()
        needsSave = false
        draftError = nil
        localID = UUID()
        setAside = nil
        question = nil
        capture.reset()
        titles.clear()
        draft = Draft()
        keptSecrets = []
        email = nil
        external = nil
        usesBrowser = false
        unfinished = nil
        foundSecurity = nil
        cursor.position = nil
        cursor.focus = MessagePosition()
        if let presetPort { port = presetPort }
        usesTracker = tracker != nil
        suggestion = nil
        edit()
    }

    func edit() {
        sendChecks = nil
        report = nil
        leftOut = nil
        receipt = nil
        destination = nil
        sent = false
        status = ""
    }

    func review() {
        do {
            report = try reviewed()
            status = ""
        } catch { status = error.localizedDescription }
    }

    /// Words that help the person, or nil when the cause means nothing to them.
    func explain(_ error: Error) -> String? {
        error is Problem || error is InvalidReport || error is Tracker.Refusal || error is GitHubRefusal ? error.localizedDescription : nil
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        guard panel.runModal() == .OK else { return }
        attach(panel.urls)
    }

    @discardableResult
    func attach(_ urls: [URL]) -> Bool {
        guard !busy, !capture.active, report == nil, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
        let files: [SelectedFile]
        do {
            files = try draft.openFiles(urls)
        } catch {
            status = (error as? Problem)?.localizedDescription ?? "Could not open the selection. No files added."
            return false
        }
        busy = true
        status = "Reading files…"
        Task {
            defer { busy = false }
            do {
                let additions = try await Task.detached { try files.map(Evidence.init) }.value
                draft.append(additions)
                place(additions)
                status = ""
            } catch let error as Problem { status = error.localizedDescription }
            catch { status = "Could not read the selection. No files added." }
        }
        return true
    }

    /// The rules decide what goes along. Whatever they would ask about stays out.
    func exportBundle() async {
        guard !busy, !capture.active, !capture.preparing else { return }
        if let report { save(report); return }
        busy = true
        await suggestTitle(whileBusy: true)
        busy = false
        do { save(try await reviewedInBackground()) } catch { status = error.localizedDescription }
    }

    func save(_ reviewed: ReviewedDraft) {
        let report = reviewed.report
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FeedbackTitle.bundleFilename(report.fields["subject"], id: report.id)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        status = "Saving…"
        Task {
            defer { busy = false }
            do {
                try await Task.detached { try report.archive().write(to: url, options: .atomic) }.value
                status = "Saved \(url.lastPathComponent)"
            } catch { status = "Couldn’t save a copy. Choose another location." }
        }
    }

    func sendDraft(connection: Connection = .direct, confirmed: LocalSendChecks? = nil,
                   dismiss: () -> Void) async {
        finishDestination()
        guard !busy, !capture.active, !capture.preparing, let url = receiver ?? issueMatch?.url else { return }
        guard !sender.brokenPromise else {
            status = Sender.brokenPromiseNote
            return
        }
        if report == nil {
            busy = true
            await suggestTitle(whileBusy: true)
            do {
                let draftID = draft.id
                let screenshotID = capture.automatic?.id
                let asked = ruleQuestions, kept = keptSecrets
                let snapshot = try await reviewedInBackground()
                let issue = receiver == nil ? issueMatch : nil
                // An answer goes where its report went.
                let custom = question == nil && url != presetReceiver
                let changed = draft.originalPort.map { $0 != port } ?? false
                let unfamiliar = (custom || changed) && !choices.trusts(placeID)
                let place = unfamiliar ? url.absoluteString : nil
                let mayAddApp = asksAboutApp
                let questions = if let issue {
                    try await issueQuestions(issue, about: snapshot, kept: kept) + asked
                } else {
                    await Task.detached {
                        snapshot.questions(kept: kept, place: place, mayAddApp: mayAddApp,
                                           checksAddresses: unfamiliar, checksFiles: unfamiliar) + asked
                    }.value
                }
                let checks = LocalSendChecks(id: draftID, endpoint: url, questions: questions, screenshotID: screenshotID)
                busy = false
                guard (receiver ?? issueMatch?.url) == url, draftID == draft.id, capture.automatic?.id == screenshotID else {
                    status = "Draft or screenshot changed. Check it and send again."
                    return
                }
                guard passes(checks, confirmed: confirmed, endpoint: url) else { return }
                leftOut = question == nil && !draft.security ? LeftOut(
                    screenshot: capture.choice == .included ? nil : capture.suggestion,
                    app: includesAppDetails ? nil : suggestion) : nil
                capture.dismissSuggestion()
                report = snapshot
                status = ""
            } catch {
                busy = false
                status = explain(error) ?? "Check the message and attached files."
                return
            }
        }
        guard let report else { return }
        await sendReviewed(report, to: url, connection: connection, dismiss: dismiss)
    }

    func sendReviewed(_ report: ReviewedDraft, to url: URL, connection: Connection = .direct,
                      dismiss: () -> Void) async {
        guard !busy, !sent, self.report?.report.id == report.report.id else { return }
        await send(report, to: url, connection: connection)
        guard sent else { return }
        if library != nil {
            guard await deleteDraft(localID) else {
                status = "Sent. Delete the saved local draft when storage is available."
                return
            }
        } else { reset() }
        dismiss()
    }

    func send(_ reviewed: ReviewedDraft, to url: URL, connection: Connection = .direct) async {
        guard !busy, !sent, destination == nil || destination == url else { return }
        let retrying = destination != nil
        busy = true
        destination = url
        defer { busy = false }
        guard await flushDraft() else {
            status = "Delivery paused until the retry copy can be saved."
            return
        }
        status = "Checking receiver…"
        do {
            let stored: @Sendable (Delivery) async -> Void = { result in
                await MainActor.run {
                    self.receipt = result
                    self.status = "Transferring files…"
                }
            }
            let delivery: Delivery
            if receiver == nil, let issueMatch {
                delivery = try await reviewed.send(to: issueMatch, answering: question, as: github)
            } else if let question { delivery = try await reviewed.answer(question, using: connection, stored: stored) }
            else { delivery = try await reviewed.send(to: url, using: connection, stored: stored) }
            if let approval, approval.endpoint == url { try approval.record(reviewed.report) }
            remember(reviewed)
            didSend?(reviewed, delivery)
            status = "Sent."
            sent = true
        } catch where error is Tracker.Refusal || error is GitHubRefusal {
            if !retrying {
                // Nothing is there, so the draft can change or go somewhere else.
                report = nil
                destination = nil
            }
            status = error.localizedDescription
        } catch let refusal as RefusedReport {
            status = "The receiver returned an error. Delivery unconfirmed."
            statusDetail = "HTTP \(refusal.status)"
        } catch { status = explain(error) ?? "Delivery unconfirmed." }
    }
}

struct Editor: View {
    @ObservedObject var model: Composer
    var connection = Connection.direct
    /// Moves the draft to Quick Feedback.
    var compact: (() -> Void)?
    var settings: () -> Void = {}
    /// The feedback window has its own toolbar, with the same choices.
    var showsTools = true
    let dismiss: () -> Void
    @State private var opened = OpenFiles<Evidence>()
    /// The height between the fields and the footer.
    @State private var space: CGFloat = 0
    @State private var showingFrom = false
    @AppStorage(Signature.usualKey) private var usuallySigned = true
    @FocusState private var editingSubject: Bool
    @FocusState private var addressing: Bool
    @State private var search = DestinationSearch()

    // The identity spec asks for it when the receiver learns a device or an account.
    private var showsFrom: Bool { showingFrom || model.draft.from != nil || knowsSender }
    private var knowsSender: Bool { model.trackerSender != nil || model.issueMatch != nil }
    /// The report no longer changes, even if it still has to arrive.
    private var settled: Bool { model.report != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group { if let report = model.report { delivery(report) } else { draft } }
                .overlay { if model.receivingFiles { DropHint() } }
                .bottomControls { footer.padding(.horizontal, DraftLayout.margin).padding(.vertical, 12) }
        }
        .overlay(alignment: .topLeading) {
            // Over everything below To, so the message stays put.
            if addressing, !search.closed {
                DestinationSuggestions(suggestions: model.destinationSuggestions(for: search.typed),
                                       highlighted: search.highlighted, choose: choose)
                    .padding(.leading, DraftLayout.margin + DraftLayout.label - 18).padding(.top, DraftLayout.row + 2)
            }
        }
        .frame(minWidth: 480, minHeight: 380)
        .background(Color(nsColor: .textBackgroundColor))
        .toolbar { if showsTools { tools } }
        .disabled(model.busy)
        .task(id: model.issueLookup) { await model.prepareIssue() }
        .task(id: model.draft.message) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            await model.suggestTitle()
        }
        .openFiles($opened, in: model)
        .id(model.localID)
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if let compact {
                Button("Quick Feedback", systemImage: "arrow.down.right.and.arrow.up.left", action: compact)
                    .help("Continue in Quick Feedback")
                    .disabled(model.capture.active || model.busy)
            }
            Button("New Draft", systemImage: "square.and.pencil") { Task { await model.newDraft() } }
                .keyboardShortcut("n")
                .help("New Draft (⌘N)")
                .disabled(model.capture.active || model.busy)
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            DestinationField(model: model, focused: $addressing, search: $search,
                             choose: choose, leave: leaveDestination)
            if settled {
                if model.draft.from != nil || knowsSender {
                    line
                    FieldRow(label: "From") { Label(model.sender.text, systemImage: model.sender.icon) }
                }
            } else if showsFrom {
                line
                FromLine(sender: model.sender, clear: model.sender.alwaysKnown ? nil : { model.draft.from = nil },
                         rename: { model.draft.from = $0 }) {
                    if model.canLink {
                        Button("Link to My Account", systemImage: "link") { Task { await model.link() } }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await model.finishLinking() }
                }
            }
            if !settled {
                line
                FieldRow(label: "Subject") {
                    FeedbackTitleField(title: $model.draft.title, prompt: "Optional")
                        .textFieldStyle(.plain).fontWeight(.medium)
                        .focused($editingSubject)
                        .onSubmit { leaveDestination() }
                    if model.draft.title?.text.isEmpty == false {
                        // An explicitly cleared subject never gets another suggestion.
                        RemoveButton(name: "subject") { model.draft.title = FeedbackTitle(text: "") }
                    }
                }
            } else if let title = model.report?.draft.title?.value {
                line
                FieldRow(label: "Subject") { Text(verbatim: title).fontWeight(.medium).textSelection(.enabled) }
            }
        }
    }

    private var line: some View { Divider().padding(.horizontal, DraftLayout.margin) }

    private func choose(_ suggestion: DestinationSuggestion?) {
        if let suggestion {
            model.enterDestination(suggestion.address ?? suggestion.title)
        }
        model.finishDestination()
        if model.canFindSecurity {
            search.closed = true
            Task { await model.findSecurity() }
            return
        }
        guard model.unfinished == nil else { return }
        leaveDestination()
    }

    private func leaveDestination() {
        addressing = false
        model.cursor.focus = model.cursor.position ?? MessagePosition()
        model.objectWillChange.send() // The message takes the focus when it updates.
    }

    private var draft: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.draft.security {
                    SecurityPanel(route: model.securityRoute, searching: model.searchingSecurity,
                                  copy: { model.copyMessage() }, undo: { model.markSecurity(false) })
                }
                // The last text box takes the space that is left. A click or a drop anywhere there lands in it.
                DraftMessage(model: model, opened: $opened, minimumHeight: 80, fills: true)
                AppLine(model: model)
                if model.handover?.signs == true { SignatureLine(draft: $model.draft) }
                suggestions
            }
            .environment(\.fileMarks, model.fileMarks)
            .disabled(model.capture.active)
            .padding(DraftLayout.margin)
            .frame(minHeight: space, alignment: .top)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { space = $0 }
    }

    private func opener(_ file: Evidence) -> (() -> Void)? {
        { opened.open(file) }
    }

    @ViewBuilder private var suggestions: some View {
        let screenshot = model.capture.automatic
        if !model.capture.active, screenshot != nil || model.capture.preparing || model.capture.needsPermission
            || model.capture.notice != nil {
            VStack(alignment: .leading, spacing: 8) {
                if screenshot != nil {
                    Text("Suggested").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                CaptureControls(model: model) { opened.open($0) }
            }
            .padding(12)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func delivery(_ reviewed: ReviewedDraft) -> some View {
        let draft = reviewed.draft
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !draft.message.isEmpty {
                    MessageReading(message: draft.message, files: draft.files, comments: draft.commentCounts, open: { opener($0) }) { preview($0) }
                        .font(.title3)
                }
                AttachmentShelves(files: draft.files, placed: draft.document,
                                  comments: draft.commentCounts, open: { opener($0) }, remove: nil,
                                  actions: { preview($0) }, detail: { _ in EmptyView() })
                Divider()
                Group {
                    if let app = draft.app { LabeledContent("App", value: app.text) }
                    ReportReference(id: reviewed.report.id)
                    if let receipt = model.receipt { Text(verbatim: ["Report received", receipt.ref].compactMap { $0 }.joined(separator: " · ")) }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(DraftLayout.margin)
        }
    }

    private func preview(_ file: Evidence) -> some View {
        Button("Preview…", systemImage: "eye") { opener(file)?() }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.capture.active { CaptureControls(model: model) { opened.open($0) } }
            HStack(spacing: 2) {
                if !settled {
                    HStack(spacing: 2) {
                        Button("Add Files…", systemImage: "paperclip") { model.choose() }
                            .keyboardShortcut("a", modifiers: [.command, .shift])
                            .help("Add Files… (⇧⌘A)")
                        CaptureMenu(model: model)
                        if offersMore { addMenu }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.accessoryBar).controlSize(.large)
                    .padding(.horizontal, 4).frame(height: 32).controlGlass()
                    .disabled(model.capture.active)
                } else if !model.busy, !model.sent {
                    Button("Edit as New Draft") { model.edit() }.controlSize(.large)
                        .help("The first copy may have arrived. A changed report counts as another one.")
                }
                // Everything here is about sending, so it sits with the button.
                VStack(alignment: .trailing, spacing: 4) { notes }
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 10)
                sendControl
            }
        }
    }

    private var canAddSignature: Bool { model.handover?.signs == true && !(model.draft.signed ?? usuallySigned) }
    private var canAddScreenshot: Bool { model.capture.choice == .excluded && model.capture.suggestion != nil }
    private var canAddApp: Bool { model.suggestion != nil && !model.includesAppDetails }
    private var offersMore: Bool { !showsFrom || model.handover?.signs == true || canAddScreenshot || canAddApp }

    /// What people add less often. It leaves out what the draft already has.
    private var addMenu: some View {
        Menu {
            if !showsFrom { Button("From") { showingFrom = true } }
            if canAddScreenshot { Button("Screenshot") { model.capture.addSuggestion(to: model) } }
            if canAddApp { Button("App Details") { model.includesAppDetails = true } }
            if model.handover?.signs == true {
                if canAddSignature { Button("Signature") { model.draft.signed = true } }
                Divider()
                Button("Signature Settings…", action: settings)
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .help("Add")
        .fixedSize()
    }

    @ViewBuilder private var notes: some View {
        // Save says enough where the app can’t send. The mark in To has the reason.
        if model.unsendable(editing: addressing && !search.submitted) == nil,
           let error = model.destinationError(editing: addressing && !search.submitted) {
            Text(verbatim: error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if let error = model.draftError { ProblemLabel(text: error) }
        if !model.status.isEmpty {
            // The button already shows that it is sending. A delivery that stops needs a look.
            if model.destination == nil || model.sent {
                HStack {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.status)
                }.font(.callout).foregroundStyle(.secondary)
            } else if !model.busy { ProblemLabel(text: model.status).help(model.statusDetail ?? "") }
        }
    }

    private var sendControl: some View {
        let save: (() -> Void)? = model.unsendable(editing: addressing && !search.submitted) == nil ? nil : saveBundle
        return SendControl(model: model, save: save) { send() } options: {
            if save == nil {
                Button("Save a Copy…", action: saveBundle).disabled(!model.canSave)
            }
            if model.issueMatch != nil, !settled {
                Button("Open Issue in Browser") {
                    model.usesBrowser = true
                    send()
                }.disabled(!model.canSend)
            }
            Toggle("This Is a Security Problem", isOn: Binding(
                get: { model.draft.security }, set: { model.markSecurity($0) }))
                .disabled(settled)
        }
        .disabled(model.capture.active)
        .sheet(item: $model.sendChecks) { checks in
            SendCheckPanel(model: model, checks: checks) { send(confirmed: $0) }
                .padding(20).frame(width: 440)
        }
    }

    private func saveBundle() { Task { await model.exportBundle() } }

    private func send(confirmed: LocalSendChecks? = nil) {
        Task {
            if model.handover != nil { await model.handOver(confirmed: confirmed, dismiss: dismiss) }
            else { await model.sendDraft(connection: connection, confirmed: confirmed, dismiss: dismiss) }
        }
    }
}
