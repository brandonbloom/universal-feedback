import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UFB

#if !SWIFT_PACKAGE
@MainActor @Observable final class FeedbackPresentation {
    static let shared = FeedbackPresentation()
    let library: Library
    var selected: Report?
    var deleting: Entry?
    var error: String?

    init(library: Library) { self.library = library }
    convenience init() { self.init(library: Library()) }

    func compose(_ message: String, useHousehold: Bool) throws {
        guard selected == nil, deleting == nil, error == nil else { throw DraftIntentError.unavailable }
        var draft = Report.newDraft(useHousehold: useHousehold)
        if !message.isEmpty {
            // The editor treats its initial value as a saved checkpoint.
            draft.message = message
            try library.reload()
            try library.save(draft)
        }
        selected = draft
    }

    // Open what was just shared unless the person is already doing something.
    func receive(_ inbox: SharedInbox?, useHousehold: Bool) {
        guard let inbox else { return }
        do {
            let shared = try library.receive(inbox, useHousehold: useHousehold)
            guard let shared, selected == nil, deleting == nil, error == nil else { return }
            selected = try library.load(shared)
        } catch { self.error = "Couldn’t add some shared items. \(error.localizedDescription)" }
    }
}

@main struct FeedbackApp: App {
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var colors
    @AppStorage("householdDestination") private var useHousehold = false
    @State private var session = HouseholdSession()
    @State private var presentation = FeedbackPresentation.shared
    private var library: Library { presentation.library }
    @State private var search = ""
    private var matches: [Entry] {
        library.entries.filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) ||
                $0.status.localizedCaseInsensitiveContains(search) ||
                $0.reference?.uuidString.localizedCaseInsensitiveContains(search) == true
        }
    }
    var body: some Scene {
        @Bindable var presentation = presentation
        return WindowGroup {
            NavigationStack {
                List(matches) { entry in
                    Button {
                        do { presentation.selected = try library.load(entry.id) }
                        catch { presentation.error = error.localizedDescription }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.title).lineLimit(2).foregroundStyle(.primary)
                            HStack {
                                Text(entry.status)
                                Spacer()
                                Text(entry.modified, style: .date).foregroundStyle(.secondary)
                            }.font(.caption)
                            if let tracked = entry.tracked {
                                ReplyBadge(report: tracked, session: session)
                            }
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { presentation.deleting = entry }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(colors.feedbackBackground)
                .searchable(text: $search, prompt: "Subject, status or reference")
                .overlay {
                    if !search.isEmpty && matches.isEmpty {
                        ContentUnavailableView.search(text: search)
                    } else if library.entries.isEmpty {
                        ContentUnavailableView {
                            VStack {
                                Image("Gus").resizable().scaledToFit().frame(height: 112)
                                    .foregroundStyle(colors.feedbackForeground).accessibilityHidden(true)
                                Text("No feedback yet")
                            }
                        } description: {
                            Text("Write a note or pick a file. Drafts stay on this device.")
                        }
                    }
                }
                .navigationTitle("Feedback")
                .toolbar {
                    if session.signedIn {
                        Button("Sign out of Fulbloom", systemImage: "rectangle.portrait.and.arrow.right") {
                            session.signOut()
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    Button { presentation.selected = Report.newDraft(useHousehold: useHousehold) } label: {
                        Label("New feedback", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(colors.feedbackForeground)
                    .foregroundStyle(colors.feedbackBackground)
                    .controlSize(.large).padding()
                }
                .task {
                    do { try library.reload() }
                    catch { presentation.error = error.localizedDescription }
                }
                .task(id: phase) {
                    guard phase == .active else { return }
                    presentation.receive(SharedInbox(), useHousehold: useHousehold)
                }
                .sheet(item: $presentation.selected) { report in
                    Editor(report: report, library: library, session: session)
                }
                .confirmationDialog("Delete only the local copy?", isPresented: .presenting($presentation.deleting),
                                    titleVisibility: .visible, presenting: presentation.deleting) { entry in
                    Button("Delete", role: .destructive) {
                        do { try library.delete(entry.id) }
                        catch { presentation.error = error.localizedDescription }
                    }
                }
                .failure($presentation.error)
            }
        }
    }
}

#endif

extension Binding where Value == Bool {
    static func presenting<T>(_ value: Binding<T?>) -> Self {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

extension View {
    func failure(_ message: Binding<String?>) -> some View {
        alert("Feedback", isPresented: .presenting(message)) {
            Button("OK") {}
        } message: { Text(message.wrappedValue ?? "") }
    }
}

struct SendConfirmation {
    private(set) var reportID: UUID?

    mutating func show(afterSaving report: Report) {
        reportID = report.delivered ? report.receipt?.id : nil
    }

    mutating func showDetails() { reportID = nil }

    func isPresented(for report: Report) -> Bool {
        reportID != nil && report.delivered && reportID == report.receipt?.id
    }
}

struct Editor: View {
    @Environment(\.colorScheme) private var colors
    @State private var confirmation = SendConfirmation()
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var report: Report
    @State private var saved: DraftSnapshot
    @State private var confirmClose = false
    @State private var recovery = DraftRecovery()
    @State private var closing = false
    @Environment(\.scenePhase) private var phase
    let library: Library
    let session: HouseholdSession
    @AppStorage("householdDestination") private var useHousehold = false
    @State private var signingIn = false
    @State private var customOrigin = ""

    private var household: Bool { Household.matches(try? report.origin()) }
    @Environment(\.dismiss) private var dismiss
    private struct PendingSend {
        let draft: Report
        let warning: String
    }
    @State private var pendingSend: PendingSend?
    @State private var showingSubject = false
    @State private var mediaExpanded = true
    @State private var annotating: Attachment?
    @State private var filesExpanded = true
    @State private var detailsExpanded = false
    @State private var picker = false
    @State private var choosePhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var document: ExportDocument?
    @State private var exporting = false
    @State private var titles = TitleSuggestions()
    @State private var busy = false
    @State private var status = ""
    @State private var error: String?

    init(report: Report, library: Library, session: HouseholdSession) {
        _report = State(initialValue: report)
        _saved = State(initialValue: DraftSnapshot(report))
        self.library = library
        self.session = session
    }

    private var locked: Bool { report.frozen != nil }
    private var needsLogin: Bool { household && !session.signedIn }
    private var dirty: Bool { saved.risksLosingEdits(in: report) }

    private var showingConfirmation: Bool {
        confirmation.isPresented(for: report) && !busy && !dirty && !closing && error == nil
    }

    var body: some View {
        if showingConfirmation {
            VStack(spacing: 20) {
                Label("Feedback sent", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 24) {
                    Button("Details") { confirmation.showDetails() }
                    Button("Done") { finishSend() }.buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(180)])
            .task(id: phase == .active && !voiceOver) {
                guard phase == .active, !voiceOver else { return }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard !Task.isCancelled, phase == .active, !voiceOver else { return }
                finishSend()
            }
        } else {
            editor
        }
    }

    private func finishSend() {
        guard showingConfirmation else { return }
        dismiss()
    }

    private var messageSection: some View {
        Section {
            if locked {
                if let title = report.frozen?.subject { Text(verbatim: title).font(.headline) }
                Text((try? report.declaration().message) ?? "Files only").textSelection(.enabled)
            } else {
                if showingSubject || report.subject != nil {
                    FeedbackTitleField(title: $report.subject)
                }
                TextField("What happened?", text: $report.message, axis: .vertical)
                    .lineLimit(3...12)
                ViewThatFits(in: .horizontal) {
                    HStack { tools }
                    VStack(alignment: .leading) { tools }
                }
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder private var tools: some View {
        Menu("Add", systemImage: "plus") {
            Button("Choose photo", systemImage: "photo") { choosePhoto = true }
            Button("Choose file", systemImage: "paperclip") { picker = true }
        }
        if !showingSubject && report.subject == nil {
            Button("Subject", systemImage: "plus") { showingSubject = true }
        }
        Spacer(minLength: 8)
        PasteButton(supportedContentTypes: [.image], payloadAction: pasteImages)
            .accessibilityLabel("Paste images")
    }

    @ViewBuilder private var attachments: some View {
        let media = report.files.filter(\.isMedia)
        let files = report.files.filter { !$0.isMedia }
        if !report.files.isEmpty {
            Section {
                if !media.isEmpty {
                    DisclosureGroup("Media (\(media.count))", isExpanded: $mediaExpanded) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: media.count == 1 || typeSize.isAccessibilitySize ? 260 : 128))],
                                  alignment: .leading, spacing: 14) {
                            ForEach(media) { file in fileRow(file) }
                        }
                    }
                }
                if !files.isEmpty {
                    DisclosureGroup("Files (\(files.count))", isExpanded: $filesExpanded) {
                        ForEach(files) { file in fileRow(file) }
                    }
                }
            } footer: {
                Text("Filenames and contents are included unchanged. Check for private details such as location metadata.")
            }
        }
    }

    private func fileRow(_ file: Attachment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if file.isMedia { AttachmentPreview(file: file) }
            HStack {
                if !file.isMedia { Image(systemName: "doc").foregroundStyle(.secondary) }
                VStack(alignment: .leading) {
                    Text(verbatim: file.info.name).lineLimit(2)
                    Text(file.bytes.count.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Menu {
                    Button("Save file…", systemImage: "square.and.arrow.down") {
                        document = ExportDocument(file: file)
                        exporting = true
                    }
                    if !locked {
                        if file.isMedia || file.info.mediaType.hasPrefix("audio/") {
                            Button("Annotate…", systemImage: "pencil.tip") { annotating = file }
                        }
                        Button("Remove", role: .destructive) {
                            perform { report.files = try report.files.removing(file, limit: 16 << 20) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(minWidth: 36, minHeight: 44)
                }
                .accessibilityLabel("Actions for \(file.info.name)")
                .buttonStyle(.borderless)
            }
            if !file.isMedia { AttachmentPreview(file: file) }
            if locked { Text(file.info.sha256).font(.caption2.monospaced()).textSelection(.enabled) }
        }
    }

    private var editor: some View {
        NavigationStack {
            Form {
                if let tracked = HouseholdReport(report) {
                    tracking(tracked)
                }
                destination
                messageSection
                if let producer = report.producer {
                    Section {
                        DisclosureGroup("Reporting app", isExpanded: $detailsExpanded) {
                            LabeledContent("Name", value: producer.name)
                            LabeledContent("Version", value: producer.version)
                        }
                    }
                }
                attachments
                if let receipt = report.receipt {
                    Section("Receipt") {
                        ReportReference(id: receipt.id)
                        Text(receipt.received)
                        Text(report.delivered ? "Sent" : "Accepted · files pending")
                    }
                }
                if busy {
                    ProgressView { Text(status) }
                }
                if report.delivered {
                    saveBundle
                }
                if locked && !busy {
                    Button("Copy to new draft", systemImage: "doc.on.doc") {
                        perform {
                            // Keep linked targets stable when copying a report with annotations.
                            let linked = report.files.contains { $0.info.profile == "annotations" }
                            let copies = linked ? report.files : report.files.map {
                                let info = Artifact(name: $0.info.name, mediaType: $0.info.mediaType,
                                                    data: $0.bytes, profile: $0.info.profile)
                                return Attachment(info: info, bytes: $0.bytes)
                            }
                            let draft = Report(subject: report.subject, message: report.message, files: copies)
                            try save(draft)
                            titles.clear()
                            report = draft
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.feedbackBackground)
            .disabled(busy)
            .task(id: DraftSnapshot(report)) {
                if dirty {
                    do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                }
                autosave()
            }
            .onChange(of: phase) { _, phase in
                if phase == .inactive { autosave() }
            }
            .task(id: report.message) {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                await suggestTitle()
            }
            .navigationTitle(report.delivered ? "Sent" : locked ? "Delivery details" : "Draft")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locked ? "Done" : "Cancel") {
                        if dirty { confirmClose = true } else { closeDiscardingEdits() }
                    }
                    .disabled(busy)
                    .confirmationDialog("Save changes to this draft?", isPresented: $confirmClose,
                                        titleVisibility: .visible) {
                        Button("Save Draft") { perform { try save(report); closing = true; dismiss() } }
                        Button("Discard Changes", role: .destructive) { closeDiscardingEdits() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                if !report.delivered {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Save options", systemImage: "ellipsis.circle") {
                            if !locked {
                                Button("Save Draft", systemImage: "tray.and.arrow.down") {
                                    perform { try save(report); closing = true; dismiss() }
                                }
                                .disabled(!dirty && !library.entries.contains { $0.id == report.id })
                                .keyboardShortcut("s")
                            }
                            saveBundle
                        }
                        .disabled(busy)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(needsLogin ? "Sign In" : locked ? "Retry" : "Send") {
                            if needsLogin {
                                perform {
                                    try save(report)
                                    signingIn = true
                                }
                            } else {
                                Task { await send() }
                            }
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(busy || (!needsLogin && !locked && report.subject?.valid == false))
                    }
                }
            }
            .alert("Send checks", isPresented: .presenting($pendingSend), presenting: pendingSend) { pending in
                Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
                Button("Continue") { Task { await send(confirmed: pending.draft) } }
            } message: { pending in
                Text(verbatim: pending.warning)
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: document?.type ?? .data,
                          defaultFilename: document?.filename) { result in
                document = nil
                if case .failure(let failure) = result { error = failure.localizedDescription }
            }
            .photosPicker(isPresented: $choosePhoto, selection: $photo, matching: .images)
            .fileImporter(isPresented: $picker, allowedContentTypes: [.data]) { result in
                perform {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    let data = try handle.read(upToCount: report.remaining + 1) ?? Data()
                    let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                    try report.attach(data, name: url.lastPathComponent, type: type ?? "application/octet-stream")
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                busy = true
                status = "Loading photo"
                Task {
                    defer { busy = false; photo = nil }
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else { throw Issue.file }
                        try report.attachImage(data, name: "Photo")
                    } catch { self.error = error.localizedDescription }
                }
            }
            .sheet(item: $annotating) { file in
                MediaCommentEditor(target: file, files: report.files) { notes in
                    guard !locked, !busy, report.files.contains(where: { $0.id == file.id }) else { throw Issue.file }
                    report.files = try report.files.replacingComments(notes, limit: 16 << 20)
                }
            }
            .sheet(isPresented: $signingIn) {
                NavigationStack {
                    HouseholdLogin { credential in
                        signingIn = false
                        guard let credential else {
                            error = "Couldn’t sign in to Fulbloom. Try again or save this draft."
                            return
                        }
                        busy = true
                        status = "Verifying destination"
                        Task {
                            defer { busy = false }
                            do { try await session.verify(credential) }
                            catch { self.error = "Couldn’t verify the Fulbloom destination. Try signing in again." }
                        }
                    }
                    .navigationTitle("Fulbloom sign-in")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { signingIn = false }
                        }
                    }
                }
            }
            .failure($error)
        }.interactiveDismissDisabled(dirty || recovery.active || busy)
    }

    private func tracking(_ tracked: HouseholdReport) -> some View {
        Section {
            if !session.signedIn {
                Button("Sign In to check for questions") { signingIn = true }
            } else if session.account?.reporter != tracked.reporter {
                Text("Sign out in the feedback library and sign back in with the account that sent this report.")
            } else {
                VStack(alignment: .leading) {
                    ReplyBadge(report: tracked, session: session, showFailure: true)
                    Link("Open tracker to view and reply", destination: tracked.tracker)
                }
            }
        } header: {
            Text("Follow-up")
        } footer: {
            Text("The tracker opens in your browser. Use the same account there. The app does not share its sign-in with your browser.")
        }
    }

    private var destination: some View {
        Section {
            if household {
                Label("Fulbloom household", systemImage: "house")
                Text(verbatim: report.destination).textSelection(.enabled)
                if session.signedIn {
                    Label("Signed in", systemImage: "checkmark.circle")
                } else if !report.delivered {
                    Text("Tap Sign In to save this draft and verify your account before sending.")
                        .foregroundStyle(.secondary)
                }
                if !locked {
                    Button("Use another destination") {
                        report.destination = customOrigin
                        useHousehold = false
                    }
                }
            } else if locked {
                Text(verbatim: report.destination).textSelection(.enabled)
            } else {
                Button("Use Fulbloom household", systemImage: "house") {
                    customOrigin = report.destination
                    report.destination = Household.origin.absoluteString
                    useHousehold = true
                }
                TextField("https://receiver.example", text: $report.destination)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            }
        } header: {
            Text("To")
        } footer: {
            if household {
                Text("Fulbloom keeps completed reports and files in the cloud without automatic expiry. Authorized agents can read reports and replies, download files and ask questions. The tracker can identify your account.")
            } else if !locked {
                if let origin = try? report.origin() {
                    Text(verbatim: "Only this draft goes to \(origin.absoluteString). Check who can read it.")
                } else {
                    Text("Choose Fulbloom for this and future drafts, or enter your own HTTPS destination.")
                }
            }
            if !locked {
                Text("Sending includes the subject, message, files, reporting app and version when shown, report ID and protocol version. This copy locks for retries.")
            }
        }
    }

    private var saveBundle: some View {
        Button("Save Bundle…", systemImage: "square.and.arrow.down") { Task { await export() } }
            .disabled(report.subject?.valid == false)
    }

    private func pasteImages(_ providers: [NSItemProvider]) {
        guard !busy, !locked, !closing, !providers.isEmpty else { return }
        busy = true
        status = "Pasting images"
        Task {
            defer { busy = false }
            do {
                let files = try await report.pastedImages(providers)
                guard !closing, !locked else { return }
                report.files.append(contentsOf: files)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func autosave() {
        guard !closing, !locked else { return }
        do { try recovery.update(report, dirty: dirty, in: library) }
        catch { self.error = "Couldn’t autosave this draft. Keep it open and try Save Draft again." }
    }

    private func closeDiscardingEdits() {
        perform {
            try recovery.discard(report.id, in: library)
            closing = true
            dismiss()
        }
    }

    private func save(_ value: Report) throws {
        try library.save(value)
        recovery = DraftRecovery()
        saved = DraftSnapshot(value)
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }

    private func suggestTitle() async {
        let message = report.message
        guard !locked, report.subject == nil,
              let title = await titles.suggestion(for: message),
              !Task.isCancelled, !locked, report.subject == nil, report.message == message else { return }
        report.subject = title
    }

    private func export() async {
        guard !busy else { return }
        busy = true
        status = "Preparing bundle"
        defer { busy = false }
        await suggestTitle()
        perform {
            let title = try report.declaration().subject
            document = ExportDocument(bundle: try report.archive(), title: title)
            exporting = true
        }
    }

    private func send(confirmed: Report? = nil) async {
        guard !busy, !report.delivered else { return }
        busy = true
        status = "Preparing feedback"
        defer { busy = false }
        do {
            if confirmed == nil {
                await suggestTitle()
                if let warning = try report.sendWarning() {
                    pendingSend = PendingSend(draft: report, warning: warning)
                    return
                }
            }
            let draft = confirmed ?? report
            let isHousehold = Household.matches(try draft.origin())
            status = "Contacting receiver"
            let transport: any Transport
            let account = isHousehold ? session.account : nil
            if isHousehold {
                guard let account else { throw FeedbackError.response(401) }
                transport = account.transport
            } else {
                transport = DirectTransport()
            }
            try await draft.send(transport: transport, reporter: account?.reporter) { update in
                try save(update)
                report = update
            } progress: { name, bytes in
                Task { @MainActor in status = "\(name) · \(bytes) bytes acknowledged" }
            }
            if !Task.isCancelled { confirmation.show(afterSaving: report) }
        } catch Issue.account {
            session.signOut()
            error = Issue.account.localizedDescription
        } catch FeedbackError.response(let code) {
            if household && Household.isLoginFailure(code) {
                session.signOut()
                error = "Sign in to Fulbloom again to retry. Your report is saved."
                return
            }
            error = "Receiver returned HTTP \(code). Your local copy is saved."
        } catch { self.error = error.localizedDescription }
    }
}


struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    let filename: String
    let type: UTType

    init(bundle: Data, title: String?) {
        data = bundle
        filename = FeedbackTitle.bundleFilename(title)
        type = UTType(filenameExtension: "ufb", conformingTo: .data) ?? .data
    }

    init(file: Attachment) {
        data = file.bytes
        filename = file.exportName
        type = UTType(filenameExtension: (filename as NSString).pathExtension, conformingTo: .data) ?? .data
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
        filename = configuration.file.preferredFilename ?? "Attachment"
        type = configuration.contentType
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
