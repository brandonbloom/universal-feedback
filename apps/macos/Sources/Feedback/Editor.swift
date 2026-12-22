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

    @Published var draft = Draft() {
        didSet {
            emailed = nil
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
            emailed = nil
            draftChanged()
        }
    }
    /// Set after the mail app opened this exact draft.
    @Published var emailed: EmailHandoff?
    @Published var mentionsUFB = UserDefaults.standard.object(forKey: EmailMessage.mentionKey) as? Bool ?? true {
        didSet {
            emailed = nil
            UserDefaults.standard.set(mentionsUFB, forKey: EmailMessage.mentionKey)
        }
    }
    var mailApp: any MailApp = DefaultMailApp()
    @Published var busy = false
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
        guard (!busy || whileBusy), draft.title == nil, report == nil,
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
        capture.reset()
        titles.clear()
        draft = Draft()
        email = nil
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
                let custom = url.port.map(String.init) != presetPort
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
            let delivery = try await reviewed.send(to: url, using: connection) { result in
                await MainActor.run {
                    self.receipt = result
                    self.status = "Transferring files…"
                }
            }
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
    @Environment(\.colorScheme) private var colors
    @ObservedObject var model: Composer
    let dismiss: () -> Void
    @State private var inspection: Evidence?
    @State private var recording: Evidence?
    @State private var annotating: Evidence?
    @State private var showingSubject = false
    @State private var hidingSubject = false
    @State private var appOpen = false
    @FocusState private var editingSubject: Bool

    private var suggestedApp: SelectedApp? { model.includesAppDetails ? nil : model.suggestion }
    private var hasSubject: Bool { !hidingSubject && (showingSubject || model.draft.title != nil) }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 18).padding(.vertical, 10)
            Divider()
            if let report = model.report { delivery(report) } else { draft }
            Divider()
            footer.padding(.horizontal, 18).padding(.vertical, 11)
        }
        .frame(minWidth: 480, minHeight: 480)
        .background(Color(nsColor: .textBackgroundColor))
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

    private var header: some View {
        HStack(spacing: 12) {
            DestinationControl(model: model)
            if model.report == nil && !hasSubject {
                Button("Subject", systemImage: "plus") {
                    showingSubject = true
                    hidingSubject = false
                    editingSubject = true
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Button("New Draft", systemImage: "square.and.pencil") { Task { await model.newDraft() } }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .keyboardShortcut("n")
                .help("New Draft")
                .disabled(model.capture.active)
        }
    }

    private var draft: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if hasSubject {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading) {
                            FeedbackTitleField(title: $model.draft.title)
                                .textFieldStyle(.plain).font(.title3.weight(.semibold))
                                .focused($editingSubject)
                        }
                        RemoveButton(name: "subject") {
                            // An explicitly cleared subject never gets another suggestion.
                            model.draft.title = FeedbackTitle(text: "")
                            hidingSubject = true
                        }
                    }
                    Divider()
                }
                let comments = model.draft.commentCounts
                MessageBlocks(draft: $model.draft, comments: comments, open: { opener($0) }) { after, _ in
                    MessageEditor(model: model, after: after, minimumHeight: model.draft.document.blocks.isEmpty ? 110 : 0)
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
                suggestions
            }
            .disabled(model.capture.active)
            .padding(18)
        }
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
                        Text("Suggested").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        if suggestedApp != nil && screenshot != nil {
                            Button("Add all") {
                                model.capture.addSuggestion(to: model)
                                if model.capture.choice == .included { model.includesAppDetails = true }
                            }.buttonStyle(.link)
                        }
                    }
                }
                CaptureControls(model: model) { inspection = $0 }
                if let app = suggestedApp {
                    HStack {
                        Text(verbatim: app.text).font(.callout)
                        Spacer()
                        Button("Add app details", systemImage: "plus") { model.includesAppDetails = true }
                            .help("Add app details")
                        Button("Dismiss app details", systemImage: "xmark") { model.suggestion = nil }
                            .help("Dismiss app details")
                    }.labelStyle(.iconOnly).buttonStyle(.borderless)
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
                if let title = draft.title?.value { Text(verbatim: title).font(.title3.bold()) }
                if !draft.message.isEmpty {
                    MessageReading(message: draft.message, files: draft.files, comments: draft.commentCounts, open: { opener($0) }) { preview($0) }
                }
                AttachmentShelves(files: draft.files, placed: draft.document,
                                  comments: draft.commentCounts, open: { opener($0) }, remove: nil,
                                  actions: { preview($0) }, detail: { _ in EmptyView() })
                Divider()
                LabeledContent("App", value: draft.app?.text ?? "Excluded")
                ReportReference(id: reviewed.report.id)
                if let receipt = model.receipt { Text(verbatim: ["Report received", receipt.ref].compactMap { $0 }.joined(separator: " · ")) }
                Button("Edit") { model.edit() }
            }
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(18)
        }
    }

    private func preview(_ file: Evidence) -> some View {
        Button("Preview…", systemImage: "eye") { opener(file)?() }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.capture.active { CaptureControls(model: model) { inspection = $0 } }
            notes
            HStack(spacing: 14) {
                if model.report == nil {
                    Menu("Add", systemImage: "plus") {
                        Button("Choose Files…", systemImage: "paperclip") { model.choose() }
                        CaptureMenu(model: model)
                    }
                    .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(model.capture.active)
                }
                if model.email == nil, let producer = model.draft.producer {
                    Text("Sent with \(producer.name) \(producer.version)").font(.caption).foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                sendControl
            }
        }
    }

    @ViewBuilder private var notes: some View {
        if model.email != nil {
            EmailNotes(model: model, dismiss: dismiss)
        } else if model.approvesMessage {
            Text("Codex can act on your message. Attachments are context only.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if let endpoint = model.receiver, model.port != model.presetPort {
            Text(verbatim: endpoint.absoluteString).font(.caption).monospaced().textSelection(.enabled)
        } else if model.receiver == nil {
            Text("Choose a destination to send, or save offline.").font(.caption).foregroundStyle(.secondary)
        }
        if let error = model.draftError { Text(error).foregroundStyle(.red) }
        if !model.status.isEmpty {
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.status)
            }
        }
    }

    private var sendControl: some View {
        HStack(spacing: 0) {
            Button { send() } label: {
                Label(model.email != nil ? "Open Email" : model.destination == nil ? "Send" : "Retry",
                      systemImage: model.email != nil ? "envelope.fill" :
                        model.destination == nil ? "paperplane.fill" : "arrow.clockwise")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 14)
            }
            .buttonStyle(SendSegmentStyle())
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(model.sent || model.draft.title?.valid == false ||
                      (model.receiver == nil && model.email == nil) || model.capture.preparing)
            Rectangle().fill(colors.feedbackBackground.opacity(0.45)).frame(width: 1, height: 18)
            Menu {
                Button("Save Draft") { Task { await model.saveDraft(dismiss: dismiss) } }
                    .keyboardShortcut("s")
                    .disabled(!model.hasDraft || model.sent)
                Button("Save Bundle…") { Task { await model.exportBundle() } }
                    .disabled(model.capture.preparing || model.draft.title?.valid == false || !model.hasDraft)
            } label: {
                Label("Save options", systemImage: "chevron.down")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(SendSegmentStyle())
            .menuIndicator(.hidden)
            .help("Save options")
        }
        .foregroundStyle(colors.feedbackBackground)
        .background(colors.feedbackForeground)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .opacity(model.busy || model.capture.active ? 0.55 : 1)
        .fixedSize()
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
            if model.email != nil { await model.openEmail(confirmed: confirmed) }
            else { await model.sendDraft(confirmed: confirmed, dismiss: dismiss) }
        }
    }
}

private struct SendSegmentStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(height: 32)
            .background(.black.opacity(configuration.isPressed ? 0.15 : 0))
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}

private struct DestinationControl: View {
    @ObservedObject var model: Composer
    @State private var inspecting = false
    @State private var customizing = false
    @State private var customPort = ""
    @State private var addressing = false
    @State private var address = ""

    private func useAddress() {
        guard EmailMessage.address(address) != nil else { return }
        model.useEmail(address)
        addressing = false
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("To").foregroundStyle(.secondary)
            if model.destination != nil {
                Label(model.receiverName, systemImage: "lock.fill").font(.headline)
            } else {
                Menu {
                    Button("Email Address…", systemImage: "envelope") {
                        address = model.email ?? ""
                        addressing = true
                    }
                    if let preset = model.presetPort {
                        Button {
                            model.usePreset()
                        } label: {
                            Label(model.presetName, systemImage: model.email == nil && model.port == preset ? "checkmark" : "desktopcomputer")
                        }
                    }
                    Button("Custom local receiver…") {
                        customPort = model.port == model.presetPort ? "" : model.port
                        customizing = true
                    }
                } label: {
                    Label(model.email ?? (model.receiver == nil ? "Choose destination" : model.receiverName),
                          systemImage: model.email == nil ? "desktopcomputer" : "envelope")
                        .fontWeight(.semibold)
                }
                .fixedSize()
                .accessibilityLabel("Destination")
                .accessibilityValue(model.email ?? model.receiverName)
                .popover(isPresented: $addressing) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Email address").font(.headline)
                        TextField("name@example.com", text: $address).frame(width: 260)
                            .textContentType(.emailAddress)
                            .accessibilityLabel("Email address")
                            .onSubmit(useAddress)
                        Text("Anyone with an address can get your feedback. They don’t need UFB. Your mail app sends it.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true).frame(width: 260, alignment: .leading)
                        HStack {
                            Spacer()
                            Button("Cancel") { addressing = false }.keyboardShortcut(.cancelAction)
                            Button("Use Address", action: useAddress)
                                .disabled(EmailMessage.address(address) == nil)
                                .keyboardShortcut(.defaultAction)
                        }
                    }.padding()
                }
                .popover(isPresented: $customizing) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Custom local receiver").font(.headline)
                        HStack(spacing: 4) {
                            Text(verbatim: "http://127.0.0.1:").monospaced()
                            TextField("Port", text: $customPort).frame(width: 75)
                                .accessibilityLabel("Local receiver port")
                        }
                        Text("Only use a receiver you trust on this Mac.")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack {
                            Spacer()
                            Button("Cancel") { customizing = false }.keyboardShortcut(.cancelAction)
                            Button("Use Receiver") {
                                model.useCustomPort(customPort)
                                customizing = false
                            }
                            .disabled(LocalReceiver.endpoint(port: customPort) == nil)
                            .keyboardShortcut(.defaultAction)
                        }
                    }.padding()
                }
            }
            if let endpoint = model.receiver {
                Button { inspecting.toggle() } label: {
                    Label("Destination details", systemImage: "info.circle").labelStyle(.iconOnly)
                }
                .buttonStyle(.plain)
                .help("Show destination address")
                .popover(isPresented: $inspecting) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.receiverName).font(.headline)
                        Text(verbatim: endpoint.absoluteString).monospaced().textSelection(.enabled)
                        Text(model.approvesMessage ? "Codex can act on your message. Attachments are context only." :
                             "This receiver runs on your Mac. Check who can access it before sharing files.")
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(width: 260, alignment: .leading).padding()
                }
            }
            Spacer()
        }
    }
}
