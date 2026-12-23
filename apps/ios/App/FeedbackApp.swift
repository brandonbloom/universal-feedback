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
    var body: some Scene {
        WindowGroup { FeedbackList() }
    }
}

private struct FeedbackList: View {
    @Environment(\.scenePhase) private var phase
    // An App's color scheme doesn't follow the device, so read it in a view.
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
    var body: some View {
        @Bindable var presentation = presentation
        return NavigationStack {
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
                if session.signedIn, session.account?.access.onDevice == false {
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
                // Look for questions about what was sent before.
                if library.entries.contains(where: { $0.tracked != nil }) { await session.resume() }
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
        reportID = report.delivered ? report.frozen?.id : nil
    }

    mutating func showDetails() { reportID = nil }

    func isPresented(for report: Report) -> Bool {
        reportID != nil && report.delivered && reportID == report.frozen?.id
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
    @AppStorage(EmailMessage.mentionKey) private var mentionsUFB = true
    @State private var emailing: EmailMessage?
    @State private var signingIn = false

    private var household: Bool { Household.matches(try? report.origin()) }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private struct PendingSend {
        let draft: Report
        let site: Site?
        let warning: String
    }
    @State private var pendingSend: PendingSend?
    /// What a site answered, and the text it was asked about.
    @State private var foundSecurity: (place: String, route: SecurityRoute)?
    @State private var cursor = MessageCursor()
    @State private var showingSubject = false
    @State private var hidingSubject = false
    @FocusState private var editingSubject: Bool
    @FocusState private var addressing: Bool
    @State private var previousDestination = ""
    @State private var showingDestination = false
    @State private var showingDestinationError = false
    @State private var viewing: Attachment?
    @State private var annotating: Attachment?
    @State private var detailsExpanded = false
    @State private var picker = false
    @State private var choosePhoto = false
    @State private var photos: [PhotosPickerItem] = []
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
    private var needsLogin: Bool { household && session.needsSignIn }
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

    private var placeName: String? {
        if household { return "Fulbloom household" }
        if let email = report.email { return email }
        guard let origin = try? report.origin(), let host = origin.host else { return nil }
        return host + (origin.port.map { ":\($0)" } ?? "")
    }

    /// The site to ask for its private contact. It may be a repository page.
    private var securitySite: String? {
        guard report.security, !locked, !household, report.email == nil else { return nil }
        if let repository = report.repository { return "https://github.com/" + repository.name }
        let text = report.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.contains(".") && !text.contains("@") ? text : nil
    }

    private var securityRoute: SecurityRoute? {
        guard report.security else { return nil }
        if household { return .chosen(Household.name) }
        if let email = report.email { return .chosen(email) }
        guard let securitySite, let foundSecurity, foundSecurity.place == securitySite else { return nil }
        return foundSecurity.route
    }

    /// Who gets an ordinary email, if this goes out as one.
    private var emailTo: String? { report.email ?? securityRoute?.email }

    private var hasSubject: Bool { !hidingSubject && (showingSubject || report.subject != nil) }

    private var draft: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 4) {
                    let icon = report.destinationIcon
                    let failure = report.destinationError(editing: addressing)
                    Text("To").foregroundStyle(.secondary).accessibilityHidden(true)
                    if let icon {
                        Image(systemName: icon.symbol)
                            .imageScale(.small)
                            .foregroundStyle(.secondary)
                            .help(icon.name)
                            .accessibilityHidden(true)
                    }
                    TextField("Email, website or repository", text: $report.destinationText)
                        .fontWeight(.semibold)
                        .foregroundStyle(failure == nil ? Color.primary : .red)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.emailAddress).textContentType(.emailAddress).submitLabel(.next)
                        .focused($addressing)
                        .accessibilityLabel(icon.map { "To, " + $0.name } ?? "To")
                        .onSubmit { finishAddress() }
                        .onChange(of: addressing) { changedAddressFocus() }
                        .frame(minHeight: 44)
                    if let failure {
                        Button { showingDestinationError = true } label: {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Destination error")
                        .accessibilityValue(failure)
                        .help(failure)
                        .popover(isPresented: $showingDestinationError) {
                            Text(failure).padding().frame(maxWidth: 300)
                                .presentationCompactAdaptation(.popover)
                        }
                    } else if placeName != nil {
                        Button("Destination details", systemImage: "info.circle") { showingDestination = true }
                            .labelStyle(.iconOnly).foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44)
                    }
                    if !hasSubject {
                        Button("Subject", systemImage: "plus") {
                            showingSubject = true
                            hidingSubject = false
                            editingSubject = true
                        }
                        .font(.callout).foregroundStyle(.secondary).frame(minHeight: 44)
                    }
                }
                .overlay {
                    if addressing {
                        GeometryReader { field in
                            DestinationSuggestions(suggestions: destinationSuggestions) { choose($0) }
                                .offset(y: field.size.height)
                        }
                    }
                }
                .zIndex(1) // The suggestions float over the message.
                .padding(.bottom, -10)
                if report.security {
                    SecurityPanel(route: securityRoute, searching: !addressing && securitySite != nil && securityRoute == nil,
                                  copy: { UIPasteboard.general.string = MessageDocument.words(report.message) },
                                  undo: { report.security = false })
                }
                if emailTo != nil {
                    Text(EmailMessage.addressNote).font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if hasSubject {
                    HStack {
                        VStack(alignment: .leading) {
                            FeedbackTitleField(title: $report.subject).font(.headline).focused($editingSubject)
                        }
                        RemoveButton(name: "subject") {
                            // An explicitly cleared subject never gets another suggestion.
                            report.subject = FeedbackTitle(text: "")
                            hidingSubject = true
                        }
                    }.padding(.vertical, -6)
                    Divider()
                }
                let comments = report.commentCounts
                MessageBlocks(draft: $report, comments: comments, open: { opener($0) }) { after, text in
                    MessageEditor(text: text, after: after, cursor: cursor,
                                  minimumHeight: report.document.blocks.isEmpty ? 130 : 0,
                                  paste: pasteImages) { moveToGallery(after) }
                } actions: { actions($0) }
                AttachmentShelves(files: report.files, placed: report.document, comments: comments,
                                  open: { opener($0) }, remove: { file in report.remove(file) },
                                  actions: { actions($0) }, detail: { AttachmentPreview(file: $0) })
                if !report.files.isEmpty {
                    Text("Filenames and contents are included unchanged. Check for private details such as location metadata.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if emailTo != nil {
                    Divider()
                    Toggle(isOn: $mentionsUFB) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mention UFB")
                            if mentionsUFB {
                                Text(verbatim: EmailMessage.mention).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if let producer = report.producer {
                    Divider()
                    Shelf(title: "Reporting app", count: 2, open: $detailsExpanded) {
                        LabeledContent("Name", value: producer.name)
                        LabeledContent("Version", value: producer.version)
                    }
                }
                if busy { ProgressView { Text(status) }.frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, 18).padding(.vertical, 6)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 20) {
                Menu("Add", systemImage: "plus") {
                    Button("Choose photos", systemImage: "photo") { choosePhoto = true }
                    Button("Choose file", systemImage: "paperclip") { picker = true }
                }.labelStyle(.titleAndIcon).fontWeight(.medium).frame(minHeight: 44)
                Spacer()
                PasteButton(supportedContentTypes: [.image], payloadAction: pasteImages)
                    .labelStyle(.titleAndIcon).buttonBorderShape(.capsule).controlSize(.small)
                    .accessibilityLabel("Paste images")
            }
            .padding(.horizontal, 18).padding(.vertical, 4)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
        .sheet(isPresented: $showingDestination) {
            NavigationStack {
                Form { destination }
                    .navigationTitle("Destination")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showingDestination = false } }
                    }
            }.presentationDetents([.medium, .large])
        }
    }

    private var destinationSuggestions: [DestinationSuggestion] {
        let recent = library.recentDestinations().map { address in
            if let match = DestinationPlugin.github.matches(address).first {
                return DestinationSuggestion(title: "GitHub Issues · " + match.name, icon: DestinationIcon.github.symbol,
                                             chosen: match.url == report.repository?.url, address: match.url.absoluteString)
            }
            let icon: DestinationIcon = if EmailMessage.address(address) != nil {
                .email
            } else if address.hasPrefix("http://") {
                .local
            } else {
                .website
            }
            return DestinationSuggestion(title: address, icon: icon.symbol,
                                         chosen: address == report.destination)
        }
        let all = [DestinationSuggestion(title: Household.name, icon: DestinationIcon.household.symbol, chosen: household)] + recent
        // The destination that was there is something to change, not something to search for.
        return DestinationSuggestion.matching(report.destination == previousDestination ? "" : report.destinationText, in: all)
    }

    private func choose(_ suggestion: DestinationSuggestion) {
        report.destinationText = suggestion.address ?? suggestion.title
        finishAddress()
    }

    private func finishAddress() {
        cursor.focus = cursor.position ?? MessagePosition()
        addressing = false
    }

    private func changedAddressFocus() {
        if addressing {
            previousDestination = report.destination
            // Typing replaces the last destination.
            DispatchQueue.main.async {
                UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
            }
        } else if let repository = report.repository {
            report.destination = repository.url.absoluteString
            useHousehold = false
        } else if placeName != nil, report.destination != previousDestination {
            useHousehold = household // New drafts start with the household only while it is the choice.
        }
    }

    private func opener(_ file: Attachment) -> (() -> Void)? {
        guard file.info.mediaType.hasPrefix("image/") else { return nil }
        return { viewing = file }
    }

    private func saveFile(_ file: Attachment) -> some View {
        Button("Save file…", systemImage: "square.and.arrow.down") {
            document = ExportDocument(file: file)
            exporting = true
        }
    }

    @ViewBuilder private func actions(_ file: Attachment) -> some View {
        if let open = opener(file) { Button("Preview", systemImage: "eye", action: open) }
        saveFile(file)
        FileActions(draft: $report, file: file, cursor: cursor, annotate: { annotating = file },
                    remove: { report.remove(file) })
    }

    private func moveToGallery(_ id: UUID?) {
        if let id { cursor.focus = report.unplace(id) }
    }

    // One picture continues the story where the person is writing. Several at once make a gallery.
    private func placeAdded(from count: Int) {
        guard report.files.count == count + 1 else { return }
        cursor.focus = report.place(report.files[count], at: cursor.position)
    }

    private var editor: some View {
        NavigationStack {
            Group {
                if locked { delivery } else { draft }
            }
            .background(locked ? colors.feedbackBackground : Color(uiColor: .systemBackground))
            .disabled(busy)
            .task(id: DraftSnapshot(report)) {
                if dirty {
                    do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                }
                autosave()
            }
            .task(id: addressing ? nil : securitySite) {
                guard !addressing, let place = securitySite, foundSecurity?.place != place else { return }
                let route = (try? await SecurityRoute.find(place)) ?? .none
                if !Task.isCancelled { foundSecurity = (place, route) }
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
                        Menu("More options", systemImage: "ellipsis.circle") {
                            if !locked {
                                Button("Save Draft", systemImage: "tray.and.arrow.down") {
                                    perform { try save(report); closing = true; dismiss() }
                                }
                                .disabled(!dirty && !library.entries.contains { $0.id == report.id })
                                .keyboardShortcut("s")
                            }
                            saveBundle
                            if !locked {
                                Divider()
                                Toggle("This Is a Security Problem", systemImage: "lock.shield", isOn: $report.security)
                            }
                        }
                        .disabled(busy)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(needsLogin ? "Sign In" : locked ? "Retry" : emailTo == nil ? "Send" : "Next") {
                            if needsLogin {
                                perform {
                                    try save(report)
                                    signingIn = true
                                }
                            } else if !locked && placeName == nil && securitySite == nil {
                                addressing = true
                            } else {
                                Task { await send() }
                            }
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(busy || (!report.security && report.repository != nil) || (!needsLogin && !locked && report.subject?.valid == false))
                    }
                }
            }
            .alert("Send checks", isPresented: .presenting($pendingSend), presenting: pendingSend) { pending in
                Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
                Button("Continue") { Task { await send(confirmed: pending) } }
                if let site = pending.site, site.audience != .private, !pending.draft.security {
                    Button("It’s a Security Problem") { report.security = true }
                }
            } message: { pending in
                Text(verbatim: pending.warning)
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: document?.type ?? .data,
                          defaultFilename: document?.filename) { result in
                document = nil
                if case .failure(let failure) = result { error = failure.localizedDescription }
            }
            .photosPicker(isPresented: $choosePhoto, selection: $photos, maxSelectionCount: max(1, 16 - report.files.count),
                          selectionBehavior: .ordered, matching: .images)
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
                    placeAdded(from: report.files.count - 1)
                }
            }
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                busy = true
                status = items.count == 1 ? "Loading photo" : "Loading photos"
                Task {
                    defer { busy = false; photos = [] }
                    do {
                        // Stage every photo so a failure never leaves part of the selection.
                        var staged = report
                        for item in items {
                            guard let data = try await item.loadTransferable(type: Data.self) else { throw Issue.file }
                            let name = staged.files.isEmpty ? "Photo" : "Photo \(staged.files.count + 1)"
                            try staged.attachImage(data, name: name)
                        }
                        let count = report.files.count
                        report.files.append(contentsOf: staged.files.dropFirst(count))
                        placeAdded(from: count)
                    } catch { self.error = error.localizedDescription }
                }
            }
            .fullScreenCover(item: $viewing) { file in
                if let image = file.previewImage { ImageViewer(image: image, name: file.info.name) }
                else {
                    ContentUnavailableView { Text("Preview unavailable") } actions: {
                        Button("Done") { viewing = nil }
                    }
                }
            }
            .sheet(item: $annotating) { file in
                MediaCommentEditor(target: file, notes: report.notes) { notes in
                    guard !locked, !busy, report.files.contains(where: { $0.id == file.id }) else { throw Issue.file }
                    report.notes = notes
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
            .modifier(EmailHandoff(message: $emailing, sent: finishEmail) { error = $0 })
            .failure($error)
        }.interactiveDismissDisabled(dirty || recovery.active || busy)
    }

    private var delivery: some View {
        Form {
            if let tracked = HouseholdReport(report) { tracking(tracked) }
            destination
            Section {
                let message = report.frozen?.message ?? ""
                if let title = report.frozen?.subject { Text(verbatim: title).font(.headline) }
                if message.isEmpty { Text("Files only") }
                else {
                    MessageReading(message: message, files: report.files, comments: report.commentCounts, open: { opener($0) }) { saveFile($0) }
                        .textSelection(.enabled)
                }
                if !report.files.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        AttachmentShelves(files: report.files, placed: MessageDocument(message),
                                          comments: report.commentCounts, open: { opener($0) }, remove: nil,
                                          actions: { saveFile($0) }, detail: { AttachmentPreview(file: $0) })
                    }
                    DisclosureGroup("Checksums") {
                        ForEach(report.files) { file in
                            VStack(alignment: .leading) {
                                Text(verbatim: file.info.name).font(.caption)
                                Text(file.info.sha256).font(.caption2.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            if let producer = report.producer {
                Section {
                    DisclosureGroup("Reporting app", isExpanded: $detailsExpanded) {
                        LabeledContent("Name", value: producer.name)
                        LabeledContent("Version", value: producer.version)
                    }
                }
            }
            if let receipt = report.receipt {
                Section("Receipt") {
                    if let id = report.frozen?.id { ReportReference(id: id) }
                    if let ref = receipt.ref { LabeledContent("At the receiver", value: ref) }
                    if let received = receipt.received { Text(received) }
                    Text(report.delivered ? "Sent" : "Awaiting receipt")
                }
            }
            if busy { ProgressView { Text(status) } }
            if report.delivered { saveBundle }
            if !busy {
                Button("Copy to new draft", systemImage: "doc.on.doc") {
                    perform {
                        let draft = Report(subject: report.subject, message: report.message, files: report.files,
                                           comments: report.comments, securityProblem: report.securityProblem)
                        try save(draft)
                        titles.clear()
                        report = draft
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func tracking(_ tracked: HouseholdReport) -> some View {
        Section {
            if session.needsSignIn {
                Button("Sign In to check for questions") { signingIn = true }
            } else if !session.signedIn {
                Button("Check for questions") { Task { await reach { try await session.connect() } } }
            } else {
                let owned = session.account?.owns(tracked.reporter) == true
                if owned { ReplyBadge(report: tracked, session: session, showFailure: true) }
                if linkable {
                    Button("Link to My Account") {
                        Task { await reach { openURL(try await session.linkAddress()) } }
                    }
                } else if owned {
                    Link("Open tracker to view and reply", destination: tracked.tracker)
                } else if session.usesDevice {
                    Text("Another account sent this. Open the tracker with that account to follow it.")
                } else {
                    Text("Sign out in the feedback library and sign back in with the account that sent this report.")
                }
            }
        } header: {
            Text("Follow-up")
        } footer: {
            Text(linkable
                ? "Your browser opens and asks you to sign in to Fulbloom. After you link this device once, you can read and answer questions about its feedback there."
                : "The tracker opens in your browser. Use the same account there. The app does not share its sign-in with your browser.")
        }
    }

    /// This device sends as itself until someone links it.
    private var linkable: Bool {
        session.signedIn && session.account?.access.onDevice == true && session.account?.person == nil
    }

    private func reach(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        status = "Contacting Fulbloom"
        defer { busy = false }
        do { try await action() } catch { self.error = error.localizedDescription }
    }

    private var destination: some View {
        Section {
            if household {
                Label("Fulbloom household", systemImage: "house")
                Text(verbatim: report.destination).textSelection(.enabled)
                if session.signedIn, session.account?.access.onDevice == false {
                    Label("Signed in", systemImage: "checkmark.circle")
                } else if session.usesDevice {
                    if !report.delivered {
                        Text("You don’t need to sign in. Apple confirms to Fulbloom that this is a genuine copy of UFB.")
                            .foregroundStyle(.secondary)
                    }
                } else if !report.delivered {
                    Text("Tap Sign In to save this draft and verify your account before sending.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(verbatim: report.destination).textSelection(.enabled)
            }
        } header: {
            if locked { Text("To") }
        } footer: {
            if household {
                Text("Fulbloom keeps completed reports and files in the cloud without automatic expiry. Authorized agents can read reports and replies, download files and ask questions. The tracker can identify your account or device.")
            } else if report.email != nil, !locked {
                Text("Your mail app sends an ordinary email with your words and files. The person who gets it doesn’t need UFB. \(EmailMessage.addressNote)")
            } else if !locked, let origin = try? report.origin() {
                Text(verbatim: "Only this draft goes to \(origin.absoluteString). The app asks the site where its feedback goes when you tap Send.")
            }
            if !locked, report.email == nil {
                Text("Sending includes the subject, message, files, reporting app and version when shown, report ID and format version. This copy locks for retries.")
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
                let count = report.files.count
                report.files.append(contentsOf: files)
                placeAdded(from: count)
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

    private func finish(_ value: Report) throws {
        try library.finish(value)
        recovery = DraftRecovery()
        saved = DraftSnapshot(value)
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }

    private func finishEmail() {
        perform {
            var copy = report
            try copy.markEmailed(contact: securityRoute?.email)
            try finish(copy)
            report = copy
            confirmation.show(afterSaving: copy)
        }
    }

    private func suggestTitle() async {
        let message = report.message
        guard !locked, report.subject == nil,
              let title = await titles.suggestion(for: MessageDocument.words(message)),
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
            let title = try report.written().fields["subject"]
            document = ExportDocument(bundle: try report.archive(), title: title)
            exporting = true
        }
    }

    private func send(confirmed: PendingSend? = nil) async {
        guard !busy, !report.delivered else { return }
        let route = securityRoute
        if report.security, !locked, route?.sends != true {
            error = route.map { $0.page == nil ? $0.message : "Open their page to report this. Your draft stays here." }
                ?? "Still looking for a private contact. Try again in a moment."
            return
        }
        busy = true
        status = "Preparing feedback"
        defer { busy = false }
        do {
            if confirmed == nil { await suggestTitle() }
            let draft = confirmed?.draft ?? report
            if let message = try draft.emailMessage(mention: mentionsUFB, contact: route?.email) {
                if confirmed == nil, let warning = try draft.emailWarning(message) {
                    pendingSend = PendingSend(draft: draft, site: nil, warning: warning)
                } else { emailing = message }
                return
            }
            let origin = try draft.origin()
            var account: HouseholdAccount?
            if Household.matches(origin) {
                status = "Contacting Fulbloom"
                try await session.connect()
                account = session.account
            }
            status = "Contacting \(origin.host ?? "the site")"
            let progress: @Sendable (Int, Int) -> Void = { sent, total in
                guard total > 0 else { return }
                Task { @MainActor in status = "Sending · \(sent * 100 / total)%" }
            }
            let connection = account?.access.connection(progress: progress) ?? .direct(progress: progress)
            let site: Site
            if let found = confirmed?.site { site = found }
            else { site = try await Site.find(origin.absoluteString, using: connection) }
            if route == .usual, site.audience != .private {
                foundSecurity = securitySite.map { ($0, .none) }
                error = "This site no longer says that feedback is private. Type an email address you trust, or save a copy."
                return
            }
            if site.send == nil, let email = site.email {
                error = "This site takes feedback by email. Change the destination to \(email)."
                return
            }
            if confirmed == nil, let warning = try draft.sendWarning(for: site) {
                pendingSend = PendingSend(draft: draft, site: site, warning: warning)
                return
            }
            try await draft.send(to: site, using: connection, reporter: account?.reporter(for: draft)) { update in
                if update.delivered { try finish(update) } else { try save(update) }
                report = update
            }
            if !Task.isCancelled { confirmation.show(afterSaving: report) }
        } catch Issue.account {
            session.signOut()
            error = Issue.account.localizedDescription
        } catch {
            if household, Household.isLoginFailure(error) {
                session.signOut()
                self.error = (session.usesDevice ? Issue.unconfirmed : .signedOut).localizedDescription
                if !locked { perform { try save(report) } }
            } else if let refusal = error as? RefusedReport {
                self.error = refusal.status == 404 && report.frozen == nil
                    ? "This site doesn’t say where to send feedback. Try an email address, or save a bundle."
                    : "Receiver returned HTTP \(refusal.status). Your local copy is saved."
            } else { self.error = error.localizedDescription }
        }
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
