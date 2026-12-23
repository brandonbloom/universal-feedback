import SwiftUI
import UFB

@MainActor
final class Composer: ObservableObject {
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
    /// The question that this draft answers.
    @Published var question: Question?

    @Published var draft = Draft() {
        didSet {
            draftChanged()
        }
    }
    @Published var suggestion: SelectedApp?
    var includesAppDetails: Bool {
        get { draft.app != nil }
        set { draft.app = newValue ? suggestion : nil }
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
    /// The address for an ordinary email. Set, it replaces the receiver.
    @Published var email: String? {
        didSet {
            draftChanged()
        }
    }
    var plugins = DestinationPlugin.macPlugins
    /// Resolved, but without direct delivery in this app.
    @Published var external: DestinationMatch? { didSet { draftChanged() } }
    /// What the person typed after “To” while it isn’t a destination yet. Nothing can be sent until it is.
    @Published var unfinished: String? { didSet { draftChanged() } }
    /// What a site answered, and the text it was asked about.
    @Published var foundSecurity: FoundSecurity?
    @Published var searchingSecurity = false
    var recentAddresses: () -> [String] = { [] }
    var mailApp: any MailApp = DefaultMailApp()
    @Published var busy = false
    /// Someone is dragging files over the message.
    @Published var receivingFiles = false
    @Published var status = ""
    @Published var receipt: Delivery?
    @Published var sent = false
    @Published var destination: URL? { didSet { draftChanged() } }
    @Published var sendChecks: LocalSendChecks?

    let capture = CaptureSession()
    var titles = TitleSuggestions()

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
        email = nil
        external = nil
        unfinished = nil
        foundSecurity = nil
        cursor.position = nil
        cursor.focus = MessagePosition()
        if let presetPort { port = presetPort }
        suggestion = nil
        edit()
    }

    func edit() {
        sendChecks = nil
        report = nil
        receipt = nil
        destination = nil
        sent = false
        status = ""
    }

    func review() {
        do {
            report = try draft.review()
            status = ""
        } catch { status = error.localizedDescription }
    }

    /// Words that help the person, or nil when the cause means nothing to them.
    func explain(_ error: Error) -> String? {
        error is Problem || error is InvalidReport ? error.localizedDescription : nil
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

    // Undecided suggestions stay out of exports and deliveries.
    func exportBundle() async {
        guard !busy, !capture.active, !capture.preparing else { return }
        if let report { save(report); return }
        busy = true
        await suggestTitle(whileBusy: true)
        busy = false
        do { save(try draft.review()) } catch { status = error.localizedDescription }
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
            } catch { status = "Could not save bundle. Choose another location." }
        }
    }

    func sendDraft(connection: Connection = .direct, confirmed: LocalSendChecks? = nil,
                   dismiss: () -> Void) async {
        guard !busy, !capture.active, !capture.preparing, let url = receiver else { return }
        if report == nil {
            busy = true
            await suggestTitle(whileBusy: true)
            do {
                let draftID = draft.id
                let screenshotID = capture.automatic?.id
                let snapshot = try draft.review()
                // An answer goes where its report went.
                let custom = question == nil && url.port.map(String.init) != presetPort
                let changed = draft.originalPort.map { $0 != port } ?? false
                let name = receiverName
                let checks = await Task.detached {
                    LocalSendChecks(reviewed: snapshot, endpoint: url, name: name,
                                    screenshotID: screenshotID, checkEvidence: custom || changed)
                }.value
                busy = false
                guard receiver == url, draftID == draft.id, capture.automatic?.id == screenshotID else {
                    status = "Draft or screenshot changed. Check it and send again."
                    return
                }
                if let checks, checks != confirmed {
                    sendChecks = checks
                    return
                }
                sendChecks = nil
                if let confirmed, confirmed != checks {
                    status = "The report or destination changed. Check it and send again."
                    return
                }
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
            if let question { delivery = try await reviewed.answer(question, using: connection, stored: stored) }
            else { delivery = try await reviewed.send(to: url, using: connection, stored: stored) }
            if let approval, approval.endpoint == url { try approval.record(reviewed.report) }
            didSend?(reviewed, delivery)
            status = "Sent."
            sent = true
        } catch let refusal as RefusedReport {
            status = "Receiver returned HTTP \(refusal.status). Delivery unconfirmed."
        } catch { status = explain(error) ?? "Delivery unconfirmed. Check the receiver and retry." }
    }
}

struct Editor: View {
    @ObservedObject var model: Composer
    var connection = Connection.direct
    /// Moves the draft to Quick Feedback.
    var compact: (() -> Void)?
    /// Moves the draft from the feedback window to a window of its own.
    var popOut: (() -> Void)?
    var settings: () -> Void = {}
    let dismiss: () -> Void
    @State private var inspection: Evidence?
    @State private var recording: Evidence?
    @State private var annotating: Evidence?
    @State private var appOpen = false
    /// The height between the fields and the footer.
    @State private var space: CGFloat = 0
    @State private var showingFrom = false
    @FocusState private var editingSubject: Bool
    @FocusState private var addressing: Bool
    @State private var search = DestinationSearch()

    private var suggestedApp: SelectedApp? { model.includesAppDetails ? nil : model.suggestion }
    private var showsFrom: Bool { showingFrom || model.draft.from != nil }
    /// The report no longer changes, even if it still has to arrive.
    private var settled: Bool { model.report != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group { if let report = model.report { delivery(report) } else { draft } }
                .overlay { if model.receivingFiles { DropHint() } }
            Divider()
            footer.padding(.horizontal, DraftLayout.margin - 7).padding(.vertical, 10)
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
        .toolbar { tools }
        .disabled(model.busy)
        .task(id: model.draft.message) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            await model.suggestTitle()
        }
        .sheet(item: $annotating) { file in
            MediaCommentEditor(target: file, notes: model.draft.notes) { notes in
                guard model.report == nil, !model.busy, model.draft.files.contains(where: { $0.id == file.id }) else {
                    throw Problem("Draft changed. Reopen the attachment.")
                }
                model.draft.notes = notes
            }
        }
        .sheet(item: $inspection) { file in
            AttachmentInspection(file: file)
        }
        .sheet(item: $recording) { RecordingPreview(file: $0) }
        .id(model.localID)
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if let compact {
                Button("Quick Feedback", systemImage: "arrow.down.right.and.arrow.up.left", action: compact)
                    .help("Continue in Quick Feedback")
                    .disabled(model.capture.active || model.busy)
            }
            if let popOut {
                Button("Open in a Window", systemImage: "macwindow.on.rectangle", action: popOut)
                    .help("Continue in its own window")
                    .disabled(model.capture.active || model.busy)
            } else {
                Button("New Draft", systemImage: "square.and.pencil") { Task { await model.newDraft() } }
                    .keyboardShortcut("n")
                    .help("New Draft (⌘N)")
                    .disabled(model.capture.active || model.busy)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            DestinationField(model: model, focused: $addressing, search: $search,
                             choose: choose, leave: leaveDestination)
            if settled {
                if model.draft.from != nil {
                    line
                    FieldRow(label: "From") { Label(model.sender.text, systemImage: model.sender.icon) }
                }
            } else if showsFrom {
                line
                FromLine(sender: model.sender, clear: model.sender.alwaysKnown ? nil : { model.draft.from = nil },
                         rename: { model.draft.from = $0 }) {}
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
                let comments = model.draft.commentCounts
                let last = model.draft.document.blocks.last?.id
                MessageBlocks(draft: $model.draft, comments: comments, open: { opener($0) }) { after, _ in
                    // The last text box takes the space that is left. A click or a drop anywhere there lands in it.
                    MessageEditor(model: model, after: after, minimumHeight: last == nil ? 80 : 0, fills: after == last)
                } actions: { actions($0) }
                .font(.title3)
                AttachmentShelves(files: model.draft.files, placed: model.draft.document, comments: comments,
                                  open: { opener($0) }, remove: { model.remove($0) },
                                  actions: { actions($0) }, detail: { _ in EmptyView() })
                if !model.draft.files.isEmpty {
                    Text("Filenames and full contents are included unchanged.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let app = model.draft.app {
                    Divider()
                    Shelf(title: "App details", count: 1, open: $appOpen) {
                        Text(verbatim: app.text).font(.callout).textSelection(.enabled)
                    }
                    .overlay(alignment: .topTrailing) {
                        RemoveButton(name: "app details") { model.includesAppDetails = false }
                    }
                }
                if model.email != nil { SignatureLine(draft: $model.draft) }
                suggestions
            }
            .disabled(model.capture.active)
            .padding(DraftLayout.margin)
            .frame(minHeight: space, alignment: .top)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { space = $0 }
    }

    private func opener(_ file: Evidence) -> (() -> Void)? {
        { if file.isRecording { recording = file } else { inspection = file } }
    }

    @ViewBuilder private func actions(_ file: Evidence) -> some View {
        Button("Preview…", systemImage: "eye") { opener(file)?() }
        FileActions(draft: $model.draft, file: file, cursor: model.cursor,
                    annotate: { annotating = file }, remove: { model.remove(file) })
    }

    @ViewBuilder private var suggestions: some View {
        let screenshot = model.capture.automatic
        let pending = suggestedApp != nil || screenshot != nil
        if !model.capture.active, pending || model.capture.preparing || model.capture.needsPermission
            || model.capture.notice != nil {
            VStack(alignment: .leading, spacing: 8) {
                if pending {
                    HStack {
                        Text("Suggested").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        if suggestedApp != nil && screenshot != nil {
                            Button("Add all") {
                                model.capture.addSuggestion(to: model)
                                if model.capture.choice == .included { model.includesAppDetails = true }
                            }.buttonStyle(.link).font(.callout)
                        }
                    }
                }
                CaptureControls(model: model) { inspection = $0 }
                if let app = suggestedApp {
                    SuggestionRow(title: app.text, detail: "The app you were using", name: "app details",
                                  add: { model.includesAppDetails = true }, dismiss: { model.suggestion = nil }) {
                        Image(systemName: "macwindow").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }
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
            if model.capture.active { CaptureControls(model: model) { inspection = $0 }.padding(.horizontal, 7) }
            // Everything here is about sending, so it sits with the button.
            Group { notes }
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 7)
            HStack(spacing: 2) {
                if !settled {
                    Group {
                        Button("Add Files…", systemImage: "paperclip") { model.choose() }
                            .keyboardShortcut("a", modifiers: [.command, .shift])
                            .help("Add Files… (⇧⌘A)")
                        CaptureMenu(model: model)
                        if model.email != nil { SignatureMenu(draft: $model.draft, settings: settings) }
                    }
                    .font(.system(size: 15))
                    .buttonStyle(QuietIconStyle(size: 32))
                    .disabled(model.capture.active)
                } else if !model.busy, !model.sent {
                    Button("Edit") { model.edit() }.padding(.leading, 7)
                }
                Spacer(minLength: 8)
                sendControl.padding(.trailing, 7)
            }
        }
    }

    @ViewBuilder private var notes: some View {
        if let error = model.destinationError(editing: addressing && !search.submitted) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: error).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Save Bundle…") { Task { await model.exportBundle() } }
                    .buttonStyle(.link)
                    .disabled(!model.canSave)
            }
            .font(.callout)
        } else if model.approvesMessage {
            Text("Codex can act on your message. Attachments are context only.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if model.receiver != nil, model.port != model.presetPort {
            Text("Only use a receiver you trust on this Mac.").font(.callout).foregroundStyle(.secondary)
        }
        if let error = model.draftError { problem(error) }
        if !model.status.isEmpty {
            // The button already shows that it is sending. A delivery that stops needs a look.
            if model.destination == nil || model.sent {
                HStack {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.status)
                }.font(.callout).foregroundStyle(.secondary)
            } else if !model.busy { problem(model.status) }
        }
    }

    private func problem(_ text: String) -> some View {
        Label { Text(verbatim: text).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
        }.font(.callout)
    }

    private var sendControl: some View {
        SendControl(model: model) { send() } options: {
            Button("Save Draft") { Task { await model.saveDraft(dismiss: dismiss) } }
                .keyboardShortcut("s")
                .disabled(!model.hasDraft || model.sent)
            Button("Save Bundle…") { Task { await model.exportBundle() } }
                .disabled(!model.canSave)
            Divider()
            Button("Say Who This Is From") { showingFrom = true }
                .disabled(showsFrom || settled)
            Toggle("This Is a Security Problem", isOn: Binding(
                get: { model.draft.security }, set: { model.markSecurity($0) }))
                .disabled(settled)
            if let producer = model.draft.producer, model.email == nil {
                Section { Text("Includes “Sent with \(producer.name) \(producer.version)”") }
            }
        }
        .disabled(model.capture.active)
        .alert("Send checks", isPresented: Binding(
            get: { model.sendChecks != nil },
            set: { if !$0 { model.sendChecks = nil } }
        ), presenting: model.sendChecks) { checks in
            // Adding returns to the draft, so the person sees the picture before it goes anywhere.
            if checks.offersScreenshot {
                Button("Add Screenshot") { model.capture.addSuggestion(to: model) }
            }
            Button(checks.offersScreenshot ? "Send Without It" : model.email == nil ? "Send Anyway" : "Continue") {
                send(confirmed: checks)
            }
            Button("Cancel", role: .cancel) {}
        } message: { checks in Text(checks.message) }
    }

    private func send(confirmed: LocalSendChecks? = nil) {
        Task {
            if model.email != nil { await model.openEmail(confirmed: confirmed, dismiss: dismiss) }
            else { await model.sendDraft(connection: connection, confirmed: confirmed, dismiss: dismiss) }
        }
    }
}

private struct DropHint: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottom) {
                Text("Drop to add to your feedback").font(.callout.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule()).padding(14)
            }
            .padding(6)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
