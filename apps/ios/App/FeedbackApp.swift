import AuthenticationServices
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
    convenience init() {
        #if DEBUG
        if Samples.requested {
            self.init(library: Samples.library())
            selected = Samples.screen
            return
        }
        #endif
        self.init(library: Library())
    }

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
    @State private var session = HouseholdSession.app
    private let signIns = SignIns.shared
    @ObservedObject private var choices = Choices.app
    @State private var showingSettings = false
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
            List {
                section("Needs Your Reply", matches.filter(session.awaitsReply))
                section("Drafts", matches.filter { !$0.delivered })
                section("Sent", matches.filter { $0.delivered && !session.awaitsReply($0) })
            }
            .scrollContentBackground(.hidden)
            .background(colors == .dark ? Color(.systemGroupedBackground) : colors.feedbackBackground)
            .animation(.default, value: matches.map(\.id))
            .animation(.default, value: session.waiting)
            .searchable(text: $search, prompt: "Search feedback")
            .overlay {
                if !search.isEmpty && matches.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if library.entries.isEmpty {
                    ContentUnavailableView {
                        VStack(spacing: 16) {
                            Image("Gus").resizable().scaledToFit().frame(height: 112)
                                .foregroundStyle(colors.feedbackForeground).accessibilityHidden(true)
                            Text("No feedback yet")
                        }
                    } actions: {
                        Button("New Feedback", action: compose).mainButton().controlSize(.large)
                    }
                }
            }
            .navigationTitle("Feedback")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }.keyboardShortcut(",")
                }
                if #available(iOS 26, *) {
                    DefaultToolbarItem(kind: .search, placement: .bottomBar)
                    ToolbarSpacer(.fixed, placement: .bottomBar)
                } else {
                    ToolbarItem(placement: .bottomBar) { Spacer() }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("New Feedback", systemImage: "square.and.pencil", action: compose).keyboardShortcut("n")
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsSheet(choices: choices, signIns: signIns) { if session.account?.access.onDevice == false { session.reset() } }
            }
            .task {
                do { try library.reload() }
                catch { presentation.error = error.localizedDescription }
                choices.learn(from: library)
            }
            .task(id: phase) {
                guard phase == .active else { return }
                presentation.receive(SharedInbox(), useHousehold: useHousehold)
                // Look for questions about what was sent before.
                if library.entries.contains(where: { $0.tracked != nil }) { await session.resume() }
            }
            .sheet(item: $presentation.selected) { report in
                Editor(report: report, library: library, session: session, signIns: signIns, choices: choices)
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

    private func compose() { presentation.selected = Report.newDraft(useHousehold: useHousehold) }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ entries: [Entry]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { entry in
                    Button {
                        do { presentation.selected = try library.load(entry.id) }
                        catch { presentation.error = error.localizedDescription }
                    } label: {
                        // A button would otherwise tint the whole row.
                        EntryRow(entry: entry, session: session).foregroundStyle(Color.primary)
                    }
                    .swipeActions { delete(entry) }
                    .contextMenu { delete(entry) }
                }
            }
        }
    }

    private func delete(_ entry: Entry) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { presentation.deleting = entry }
    }
}

private struct EntryRow: View {
    let entry: Entry
    let session: HouseholdSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: entry.title).fontWeight(.medium).lineLimit(2).foregroundStyle(.primary)
                Spacer(minLength: 0)
                Text(verbatim: entry.modified.brief).font(.subheadline).foregroundStyle(.secondary).fixedSize()
            }
            HStack(spacing: 6) {
                if entry.unconfirmed { Text("Unconfirmed").fontWeight(.medium).foregroundStyle(.orange) }
                if let place = entry.place { Text(verbatim: place).lineLimit(1).truncationMode(.middle) }
                else { Text("No destination") }
                if entry.files > 0 {
                    Label("\(entry.files)", systemImage: "paperclip").labelStyle(TightLabel())
                        .accessibilityLabel(entry.files == 1 ? "1 file" : "\(entry.files) files")
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .modifier(QuestionCheck(report: entry.tracked, session: session))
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
    @State private var confirmation = SendConfirmation()
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var report: Report
    @State private var saved: DraftSnapshot
    @State private var confirmDelete = false
    @State private var closing = false
    @Environment(\.scenePhase) private var phase
    let library: Library
    let session: HouseholdSession
    let signIns: SignIns
    @AppStorage("householdDestination") private var useHousehold = false
    @ObservedObject private var choices: Choices
    @State private var emailing: EmailMessage?
    /// The report as that email has it.
    @State private var emailed: Report?
    @State private var offer: SignInOffer?
    @Environment(\.webAuthenticationSession) private var browser

    private var household: Bool { Household.matches(try? report.origin()) }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private struct PendingSend: Identifiable {
        let id = UUID()
        var draft: Report
        let place: SendPlace
        let site: Site?
        let signIn: UUID?
        let questions: [SendQuestion]
    }
    @State private var pendingSend: PendingSend?
    /// Answered, and waiting for its panel to close.
    @State private var confirmedSend: PendingSend?
    /// What the destination says about itself, and the address it was asked at.
    @State private var found: (place: String, site: Site)?
    @State private var showingFrom = false
    /// What a site answered, and the text it was asked about.
    @State private var foundSecurity: (place: String, route: SecurityRoute)?
    @State private var cursor: MessageCursor
    @State private var focusRequest = 0
    /// The height that the draft can fill.
    @State private var space: CGFloat = 0
    @State private var showingSignature = false
    @State private var canPaste = false
    @FocusState private var addressing: Bool
    @State private var previousDestination = ""
    @State private var showingDetails = false
    /// Set while a sent report is open.
    @State private var conversation: Conversation?
    @State private var viewing: Attachment?
    @State private var annotating: Attachment?
    @State private var picker = false
    @State private var choosePhoto = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var document: ExportDocument?
    @State private var exporting = false
    @State private var titles = TitleSuggestions()
    @State private var busy = false
    @State private var status = ""
    @State private var error: String?
    /// Why the last try to send stopped. It stays beside the button.
    @State private var problem: String?
    /// What came back from that try, for looking up.
    @State private var answer: String?

    init(report: Report, library: Library, session: HouseholdSession, signIns: SignIns? = nil, choices: Choices? = nil,
         found: (place: String, site: Site)? = nil, conversation: Conversation? = nil) {
        _choices = ObservedObject(wrappedValue: choices ?? .app)
        _conversation = State(initialValue: conversation)
        _found = State(initialValue: found)
        _report = State(initialValue: report)
        _saved = State(initialValue: DraftSnapshot(report))
        // An empty draft starts in the message.
        let empty = report.frozen == nil && report.message.isEmpty && report.files.isEmpty
        _cursor = State(initialValue: MessageCursor(focus: empty ? MessagePosition() : nil))
        self.library = library
        self.session = session
        self.signIns = signIns ?? .shared
    }

    private var locked: Bool { report.frozen != nil }
    private var needsLogin: Bool { household && session.needsSignIn }
    private var dirty: Bool { saved.risksLosingEdits(in: writing) }

    /// The draft on screen: this report, or what the person adds once it was sent.
    private var writing: Report {
        get { report.delivered ? conversation?.reply ?? report : report }
        nonmutating set { if report.delivered { conversation?.reply = newValue } else { report = newValue } }
    }
    private var draftBinding: Binding<Report> { Binding { writing } set: { writing = $0 } }
    private var canEdit: Bool { writing.frozen == nil }

    private var showingConfirmation: Bool {
        confirmation.isPresented(for: report) && !busy && !dirty && !closing && error == nil
    }

    var body: some View {
        if showingConfirmation {
            VStack(spacing: 14) {
                SentMark()
                VStack(spacing: 4) {
                    Text("Feedback sent").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(verbatim: [report.destinationName, report.receipt?.ref].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                HStack(spacing: 12) {
                    Button("Details") { confirmation.showDetails() }.sideButton()
                    Button("Done") { finishSend() }.mainButton()
                }.controlSize(.large).padding(.top, 6)
            }
            .padding()
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(270)])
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

    /// The site to ask what it wants to know. Choosing one contacts it, but sends nothing from the draft.
    private var website: String? {
        guard !household, report.email == nil, report.repository == nil else { return nil }
        return (try? report.origin())?.absoluteString
    }
    private var site: Site? {
        guard var site = found.flatMap({ $0.place == website ? $0.site : nil }) else { return nil }
        // Earlier reports keep their visibility when a site changes its mind.
        if let own = conversation?.tracked?.visibility { site.visibility = own }
        return site
    }

    /// The place in To, once this device knows who can read what goes there.
    private var place: SendPlace? {
        if let emailTo { return SendPlace(email: emailTo) }
        guard let origin = try? report.origin(), let site = household ? self.site ?? Site() : self.site else { return nil }
        return SendPlace(name: report.destinationName, origin: origin, site: site)
    }

    private var locationRule: Choice { choices.rule(.location, for: place?.key) }

    /// Signs on photos that say where they were taken.
    private var fileMarks: FileMarks {
        FileMarks { id in
            guard canEdit, let file = writing.files.first(where: { $0.id == id }), PhotoLocation.isIn(file) else { return nil }
            // Send asks about this one, so nothing has happened to it yet.
            guard locationRule != .ask || writing.keepsLocation?[id] != nil else { return nil }
            return AnyView(LocationMark(keeps: Binding { writing.keepsLocation(file, rule: locationRule) } set: {
                writing.keepsLocation = (writing.keepsLocation ?? [:]).merging([id: $0]) { $1 }
            }))
        }
    }

    /// The account this would go out with. A retry keeps the one it started with.
    private func signIn(for site: Site?) -> SignIn? {
        guard !household, let address = site?.send?.url else { return nil }
        let current = signIns.find(for: address)
        if locked, report.senderRefused != true { return current?.id == report.sentAs?.signIn ? current : nil }
        return report.withholdsAccount == true && site?.identity?.required != true ? nil : current
    }

    private func accountName(_ signIn: SignIn) -> String {
        signIn.person ?? "Your account at \(signIn.resource.host() ?? "this site")"
    }

    private var sender: Sender {
        if emailTo != nil { return Sender(known: .email, name: report.from, alwaysKnown: true) }
        if household { return Sender(known: session.sender, name: report.from, alwaysKnown: true) }
        let known = signIn(for: site).map { Sender.Known(name: accountName($0), icon: Sender.account) }
        return Sender(known: known, name: report.from, alwaysKnown: site?.identity?.required == true)
    }

    private var showsFrom: Bool {
        // Everyone knows that an email shows their address.
        showingFrom || report.from != nil || emailTo == nil && (sender.known != nil || sender.alwaysKnown || site?.identity != nil)
    }

    /// The site’s own reason for asking waits until someone taps Sign In.
    private var fromNote: String? {
        guard !household, emailTo == nil, let identity = site?.identity, identity.required, identity.resource == nil,
              signIn(for: site) == nil else { return nil }
        return "This site requires signing in, and UFB can’t do that here yet."
    }

    private var fromLine: some View {
        let account = site?.send.flatMap { signIns.find(for: $0.url) }
        let asks = site?.identity?.resource != nil && emailTo == nil
        return HStack(alignment: .top, spacing: 8) {
            FromLine(sender: sender, note: fromNote, clear: sender.alwaysKnown ? nil : {
                report.from = nil
                report.withholdsAccount = true
            }, rename: { name in
                report.from = name
                // Anonymous takes the account off too.
                if name == Sender.anonymous { report.withholdsAccount = true }
            }) {
                if let account, emailTo == nil {
                    Button(accountName(account), systemImage: Sender.account) {
                        report.from = nil
                        report.withholdsAccount = nil
                    }
                }
                if asks {
                    Button(account == nil ? "Sign In…" : "Use Another Account…", systemImage: "person.badge.key") {
                        Task { await offerSignIn() }
                    }
                }
            }
            if asks, account == nil {
                Button("Sign In…") { Task { await offerSignIn() } }
                    .font(.callout.weight(.medium)).buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.primary)
                    .controlSize(.small).fixedSize().frame(minHeight: DraftSpace.row)
            }
        }
    }

    /// The destination is known and nobody is changing it.
    private var showsToken: Bool { !addressing && report.destinationIcon != nil }

    private var destinationField: some View {
        let icon = report.destinationIcon
        let failure = report.destinationError(editing: addressing)
        return VStack(alignment: .leading, spacing: 0) {
            FieldRow(label: "To") {
                ZStack(alignment: .leading) {
                    TextField("Email, website or repository", text: $report.destinationText)
                        .foregroundStyle(failure == nil ? Color.primary : .red)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.emailAddress).textContentType(.emailAddress).submitLabel(.next)
                        .focused($addressing)
                        .accessibilityLabel(icon.map { "To, " + $0.name } ?? "To")
                        .onSubmit { finishAddress() }
                        .onChange(of: addressing) { changedAddressFocus() }
                        .frame(maxWidth: .infinity, minHeight: DraftSpace.row)
                        .opacity(showsToken ? 0 : 1)
                    if showsToken, let icon {
                        Button { addressing = true } label: {
                            DestinationToken(name: report.destinationName, icon: icon, failed: failure != nil)
                                .frame(minHeight: DraftSpace.row).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("To, \(icon.name), \(report.destinationName)")
                        .accessibilityHint("Change the destination")
                    }
                }
                if failure == nil, placeName != nil, report.email == nil, !addressing { destinationDetails }
            }
            if let failure {
                Text(verbatim: failure).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, DraftSpace.margin)
    }

    /// Who can read the report, once the place has said. It opens the rest of what is known about the place.
    private var destinationDetails: some View {
        Button { showingDetails = true } label: {
            Group {
                if let place {
                    VisibilityIcon(visibility: place.visibility, trusted: choices.trusts(place.key))
                } else {
                    Image(systemName: "info.circle").foregroundStyle(.secondary).accessibilityLabel("Destination details")
                }
            }
            .font(.callout).fixedSize()
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the details")
    }

    private var line: some View { Divider().padding(.leading, DraftSpace.margin) }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 0) {
            destinationField
                .overlay {
                    if addressing {
                        GeometryReader { field in
                            DestinationSuggestions(suggestions: destinationSuggestions) { choose($0) }
                                .padding(.horizontal, DraftSpace.margin - 6)
                                .offset(y: field.size.height)
                        }
                    }
                }
                .zIndex(1) // The suggestions float over the message.
            line
            if showsFrom, !addressing {
                fromLine.padding(.horizontal, DraftSpace.margin).padding(.bottom, fromNote == nil ? 0 : 12)
                line
            }
            FieldRow(label: "Subject") {
                VStack(alignment: .leading, spacing: 4) { FeedbackTitleField(title: $report.subject, prompt: "Optional").fontWeight(.medium) }
                if report.subject?.text.isEmpty == false {
                    // An explicitly cleared subject never gets another suggestion.
                    RemoveButton(name: "subject") { report.subject = FeedbackTitle(text: "") }.padding(.trailing, -10)
                }
            }
            .padding(.horizontal, DraftSpace.margin)
            line
        }
    }

    private var draft: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                fields.zIndex(1)
                VStack(alignment: .leading, spacing: 14) {
                    if report.security {
                        SecurityPanel(route: securityRoute, searching: !addressing && securitySite != nil && securityRoute == nil,
                                      copy: { UIPasteboard.general.string = MessageDocument.words(report.message) },
                                      undo: { report.security = false })
                    }
                    let comments = report.commentCounts
                    MessageBlocks(draft: $report, comments: comments, open: { opener($0) }) { after, text in
                        MessageEditor(text: text, draft: draftBinding, after: after, cursor: cursor, focusRequest: focusRequest,
                                      paste: pasteImages) { moveToGallery(after) }
                    } actions: { actions($0) }
                    AttachmentShelves(files: report.files, placed: report.document, comments: comments,
                                      open: { opener($0) }, remove: { file in report.remove(file) },
                                      actions: { actions($0) }, detail: { AttachmentPreview(file: $0) })
                    if emailTo != nil { SignatureLine(report: $report) }
                }
                .padding(.horizontal, DraftSpace.margin).padding(.top, 14)
                // Tapping the empty space below continues the message.
                Color.clear.frame(minHeight: 60, maxHeight: .infinity).contentShape(Rectangle())
                    .onTapGesture {
                        cursor.focus = report.document.end
                        focusRequest += 1
                    }
                    .accessibilityHidden(true)
            }
            .frame(minHeight: space, alignment: .top)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height - $0.safeAreaInsets.top - $0.safeAreaInsets.bottom } action: { space = $0 }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { problemBar }
        .safeAreaInset(edge: .bottom, spacing: 0) { attachBar }
        .animation(.snappy, value: problem)
        .animation(.snappy, value: showsFrom)
        .animation(.snappy, value: report.security)
        .modifier(ClipboardWatch(hasImages: $canPaste))
        .onChange(of: DraftSnapshot(report)) { problem = nil }
        .sheet(isPresented: $showingSignature) { SignatureSettings() }
    }

    /// Right under the button that ran into it.
    @ViewBuilder private var problemBar: some View {
        if let problem {
            HStack(alignment: .firstTextBaseline) {
                Problem(text: problem)
                Spacer(minLength: 0)
                RemoveButton(name: "message") { self.problem = nil }.padding(.vertical, -12)
            }
            .padding(.horizontal, DraftSpace.margin).padding(.vertical, 12)
            .background(.bar)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private var attachBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                if busy {
                    ProgressView { Text(status) }.progressViewStyle(TightProgress()).padding(.horizontal, 10).frame(minHeight: 44)
                } else {
                    Button("Add Photos", systemImage: "photo") { choosePhoto = true }.frame(width: 48, height: 44)
                    Button("Add a File", systemImage: "paperclip") { picker = true }.frame(width: 48, height: 44)
                    if !report.delivered, !showsFrom || emailTo != nil {
                        Menu("Add", systemImage: "plus") {
                            if !showsFrom {
                                Button("From", systemImage: "person.crop.circle") { showingFrom = true }
                            }
                            if emailTo != nil { SignatureItems(report: $report) { showingSignature = true } }
                        }.frame(width: 48, height: 44)
                    }
                }
            }
            .labelStyle(.iconOnly).imageScale(.large).tint(.primary)
            .modifier(FloatingBar())
            Spacer(minLength: 0)
            // Only when there is a picture to paste. The system asks no question for this button.
            if canPaste, !busy {
                PasteButton(supportedContentTypes: [.image], payloadAction: pasteImages)
                    .labelStyle(.titleAndIcon).buttonBorderShape(.capsule)
                    .accessibilityLabel("Paste images")
            }
        }
        .padding(.horizontal, DraftSpace.margin).padding(.vertical, 8)
        .animation(.snappy, value: canPaste)
    }

    private var destinationSuggestions: [DestinationSuggestion] {
        // A place that changed who can read its reports is in the list twice.
        var seen = Set<String>()
        let places = choices.destinations.filter { $0.icon != .household && seen.insert($0.address.lowercased()).inserted }
        let known = places.map { place in
            DestinationSuggestion(title: place.address, icon: place.icon,
                                  chosen: place.address.caseInsensitiveCompare(report.destinationName) == .orderedSame,
                                  address: place.destination)
        }
        let repositories = library.repositories().compactMap { name in
            DestinationPlugin.github.matches(name).first.map { match in
                DestinationSuggestion(title: "GitHub Issues · " + match.name, icon: .github,
                                      chosen: match.url == report.repository?.url, address: match.url.absoluteString)
            }
        }
        let home = [DestinationSuggestion(title: Household.name, icon: .household, chosen: household)]
        // The destination that was there is something to change, not something to search for.
        let words = report.destination == previousDestination ? "" : report.destinationText
        // The list doesn’t scroll, so both kinds get a share of it.
        guard !words.allSatisfy(\.isWhitespace) else { return home + Array(known.prefix(4)) + Array(repositories.prefix(2)) }
        return Array(DestinationSuggestion.matching(words, in: home + known + repositories).prefix(6))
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
        FileActions(draft: draftBinding, file: file, cursor: cursor, annotate: { annotating = file },
                    remove: { writing.remove(file) })
    }

    private func moveToGallery(_ id: UUID?) {
        if let id { cursor.focus = writing.unplace(id) }
    }

    // One picture continues the story where the person is writing. Several at once make a gallery.
    private func placeAdded(from count: Int) {
        guard writing.files.count == count + 1 else { return }
        cursor.focus = writing.place(writing.files[count], at: cursor.position)
    }

    private var editor: some View {
        NavigationStack {
            Group {
                if locked { delivery } else { draft }
            }
            .background(Color(uiColor: .systemBackground))
            .environment(\.fileMarks, fileMarks)
            .disabled(busy)
            .task(id: DraftSnapshot(writing)) {
                if dirty {
                    do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                }
                autosave()
            }
            .task(id: addressing ? nil : securitySite) {
                guard !addressing, let place = securitySite, foundSecurity?.place != place else { return }
                let route = (try? await SecurityRoute.find(place, using: .app)) ?? .none
                if !Task.isCancelled { foundSecurity = (place, route) }
            }
            .task(id: addressing || locked && !follows ? nil : website) {
                guard !addressing, !locked || follows, let website,
                      let site = try? await Site.find(website, using: .app), !Task.isCancelled else { return }
                found = (website, site)
                if let signIn = signIn(for: site) { await identify(signIn, at: site) }
            }
            .task(id: report.delivered ? report.id : nil) { await openConversation() }
            .onChange(of: phase) { _, phase in
                if phase == .inactive { autosave() }
                if phase == .active { Task { await refresh() } }
            }
            .task(id: report.message) {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                await suggestTitle()
            }
            .navigationTitle(report.delivered ? "Sent Feedback" : locked ? "Feedback" : "New Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        autosave()
                        // A draft that couldn’t be saved stays open.
                        guard !dirty else { return }
                        closing = true
                        dismiss()
                    }
                    .disabled(busy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More options", systemImage: moreIcon) { options }.disabled(busy)
                        .confirmationDialog("Delete this draft?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete Draft", role: .destructive, action: deleteDraft)
                        }
                }
                if !report.delivered || conversation?.takesReply == true {
                    if #available(iOS 26, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                    ToolbarItem(placement: .confirmationAction) { mainAction }
                }
            }
            .sheet(isPresented: $showingDetails) {
                NavigationStack {
                    Form {
                        destination
                        if locked { details }
                    }
                    .navigationTitle(locked ? "Details" : "Destination")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showingDetails = false } }
                    }
                }.presentationDetents([.medium, .large])
            }
            .sheet(item: $pendingSend, onDismiss: {
                // Sending can open a sheet of its own.
                guard let confirmed = confirmedSend else { return }
                confirmedSend = nil
                Task { await send(confirmed: confirmed) }
            }) { pending in
                SendCheckSheet(place: pending.place, questions: pending.questions,
                               security: pending.place.isOpen && !pending.draft.security && !report.delivered ? {
                                   report.security = true
                                   pendingSend = nil
                               } : nil) { answers in
                    var confirmed = pending
                    confirmed.draft.answer(pending.questions, with: answers, for: pending.place, choices: choices)
                    writing = confirmed.draft
                    confirmedSend = confirmed
                    pendingSend = nil
                }
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: document?.type ?? .data,
                          defaultFilename: document?.filename) { result in
                document = nil
                if case .failure(let failure) = result { error = failure.localizedDescription }
            }
            .photosPicker(isPresented: $choosePhoto, selection: $photos, maxSelectionCount: max(1, 16 - writing.files.count),
                          selectionBehavior: .ordered, matching: .images)
            .fileImporter(isPresented: $picker, allowedContentTypes: [.data]) { result in
                perform {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    let data = try handle.read(upToCount: writing.remaining + 1) ?? Data()
                    let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                    try writing.attach(data, name: url.lastPathComponent, type: type ?? "application/octet-stream")
                    placeAdded(from: writing.files.count - 1)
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
                        var staged = writing
                        for item in items {
                            guard let data = try await item.loadTransferable(type: Data.self) else { throw Issue.file }
                            let name = staged.files.isEmpty ? "Photo" : "Photo \(staged.files.count + 1)"
                            try staged.attachImage(data, name: name)
                        }
                        let count = writing.files.count
                        writing.files.append(contentsOf: staged.files.dropFirst(count))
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
                MediaCommentEditor(target: file, notes: writing.notes) { notes in
                    guard canEdit, !busy, writing.files.contains(where: { $0.id == file.id }) else { throw Issue.file }
                    writing.notes = notes
                }
            }
            .alert("Sign in to \(offer?.place ?? "")?", isPresented: .presenting($offer), presenting: offer) { offer in
                Button("Cancel", role: .cancel) {}
                Button("Continue") { Task { await signIn(offer) } }
            } message: { Text(verbatim: $0.message) }
            .modifier(EmailHandoff(message: $emailing, sent: finishEmail) { error = $0 })
            .failure($error)
        }.interactiveDismissDisabled(dirty || busy)
    }

    /// A toolbar button already has a circle around it on newer systems.
    private var moreIcon: String { if #available(iOS 26, *) { "ellipsis" } else { "ellipsis.circle" } }

    /// Where the app can’t send, saving takes the button.
    private var onlySaves: Bool { !report.security && report.repository != nil }

    @ViewBuilder private var mainAction: some View {
        if report.delivered {
            Button(canEdit ? "Send" : "Retry") { Task { await sendReply() } }.mainButton()
                .disabled(busy || writing.isBlank).keyboardShortcut(.return, modifiers: .command)
        } else if onlySaves {
            Button("Save") { Task { await export() } }.mainButton().disabled(busy || isEmpty || report.subject?.valid == false)
        } else {
            sendButton.keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var isEmpty: Bool { report.files.isEmpty && report.message.allSatisfy(\.isWhitespace) }

    private var sendButton: some View {
        Button(needsLogin ? "Sign In" : locked ? "Retry" : emailTo == nil ? "Send" : "Next") {
            if needsLogin {
                perform { try save(report) }
                Task { await offerSignIn() }
            } else if !locked && placeName == nil && securitySite == nil {
                addressing = true
            } else {
                Task { await send() }
            }
        }
        .mainButton()
        .disabled(busy || (!needsLogin && !locked && (isEmpty || report.subject?.valid == false)))
    }

    @ViewBuilder private var options: some View {
        if report.delivered, conversation != nil {
            if !canEdit {
                Button("Edit as New Reply", systemImage: "square.and.pencil") {
                    perform {
                        try conversation?.editAsNew()
                        saved = DraftSnapshot(writing)
                        problem = nil
                    }
                }
                Divider()
            }
            if linkable, household {
                Button("Link to My Account", systemImage: "link") {
                    Task { await reach { openURL(try await session.linkAddress()) } }
                }
            } else if let page {
                Link(destination: page) { Label("Open in Browser", systemImage: "safari") }
            }
        }
        if !onlySaves || locked { saveBundle }
        if locked {
            Button("Details", systemImage: "info.circle") { showingDetails = true }
            copyButton
        } else {
            Divider()
            Toggle("This Is a Security Problem", systemImage: "exclamationmark.shield", isOn: $report.security)
            Divider()
            Button("Delete Draft", systemImage: "trash", role: .destructive) { confirmDelete = true }.disabled(report.isBlank)
        }
    }

    private var copyButton: some View {
        Button("Edit as New Draft", systemImage: "square.and.pencil") {
            autosave() // Keeps an unfinished reply.
            perform {
                var draft = Report(subject: report.subject, message: report.message, files: report.files,
                                   comments: report.comments, securityProblem: report.securityProblem,
                                   from: report.from)
                draft.signed = report.signed
                try save(draft)
                titles.clear()
                problem = nil
                conversation = nil
                report = draft
            }
        }
    }

    /// When the receiver got it, or when this device last touched it.
    private var deliveryDate: Date {
        report.receipt?.received.flatMap(Date.init(receiver:)) ?? report.modified
    }

    private var delivery: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    deliveryHeader
                    ThreadMessage(author: .person, date: deliveryDate, unconfirmed: !report.delivered) {
                        copy(of: report)
                    }
                    if let conversation {
                        ForEach(conversation.messages) { message in
                            line
                            ThreadMessage(author: message.isFromTeam ? message.asks ? .question : .team : .person, date: message.date) {
                                if let own = message.copy { copy(of: own) }
                                else { Text(verbatim: message.text).textSelection(.enabled) }
                            }
                            .id(message.id)
                        }
                        followState(conversation)
                        if conversation.takesReply { line; replyMessage }
                    }
                }
            }
            .refreshable { await refresh() }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: conversation?.messages.last { $0.asks }?.id) { _, question in
                // What waits for the person comes into view with the reply below it.
                if let question { withAnimation { scroll.scrollTo(question, anchor: .top) } }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { problemBar }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if conversation?.takesReply == true, canEdit { attachBar } else if busy {
                ProgressView { Text(status) }.progressViewStyle(TightProgress())
                    .padding(.horizontal, 10).frame(minHeight: 44).modifier(FloatingBar()).padding(.vertical, 8)
            }
        }
        .modifier(ClipboardWatch(hasImages: $canPaste))
        .animation(.snappy, value: problem)
        .animation(.snappy, value: conversation?.messages.count)
        .onChange(of: DraftSnapshot(writing)) { if canEdit { problem = nil } }
    }

    private var deliveryHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            let status = conversation?.tracked?.status, ref = conversation?.tracked?.ref ?? report.receipt?.ref
            if report.frozen?.subject != nil || status != nil || ref != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let title = report.frozen?.subject {
                        Text(verbatim: title).font(.title2.weight(.bold)).textSelection(.enabled)
                    }
                    if status != nil || ref != nil {
                        HStack(spacing: 8) {
                            if let status {
                                let asks = conversation?.tracked?.needsReply == true
                                Text(verbatim: status).fontWeight(.medium)
                                    .foregroundStyle(asks ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                                    .padding(.horizontal, 9).padding(.vertical, 3)
                                    .background(asks ? AnyShapeStyle(.orange.opacity(0.14)) : AnyShapeStyle(.primary.opacity(0.07)), in: Capsule())
                                    .accessibilityLabel("Status: \(status)")
                            }
                            if let ref { Text(verbatim: ref).foregroundStyle(.secondary) }
                        }.font(.subheadline)
                    }
                }
                .padding(.horizontal, DraftSpace.margin).padding(.top, 8).padding(.bottom, 10)
            }
            FieldRow(label: "To") {
                DestinationToken(name: report.destinationName, icon: report.destinationIcon ?? .other)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("To, \(report.destinationName)")
                Spacer(minLength: 0)
                if report.email == nil { destinationDetails }
            }.padding(.horizontal, DraftSpace.margin)
            line
            if report.from != nil || report.sentAs != nil {
                let sender = Sender(known: report.sentAs.map { .init(name: $0.name, icon: Sender.account) }, name: report.from)
                FieldRow(label: "From") { Label { Text(verbatim: sender.text) } icon: { Image(systemName: sender.icon) } }
                    .padding(.horizontal, DraftSpace.margin)
                line
            }
        }
    }

    /// A message that can’t change anymore, with its files in place.
    @ViewBuilder private func copy(of sent: Report) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            let message = sent.frozen?.message ?? ""
            if !message.isEmpty {
                MessageReading(message: message, files: sent.files, comments: sent.commentCounts,
                               open: { opener($0) }) { saveFile($0) }
                    .textSelection(.enabled)
            }
            AttachmentShelves(files: sent.files, placed: MessageDocument(message),
                              comments: sent.commentCounts, open: { opener($0) }, remove: nil,
                              actions: { saveFile($0) }, detail: { AttachmentPreview(file: $0) })
        }
    }

    @ViewBuilder private func followState(_ conversation: Conversation) -> some View {
        Group {
            switch conversation.failure {
            // A device that Apple confirms has nothing to sign in to.
            case .signIn where !household || session.needsSignIn: Button("Sign In…") { Task { await offerSignIn() } }
            case .otherAccount: Text("Sent from another account").foregroundStyle(.secondary)
            case .gone: Text("The receiver no longer has this report.").foregroundStyle(.secondary)
            case .signIn, .unavailable:
                HStack {
                    Text("Couldn’t load replies.").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Try Again") { Task { await refresh() } }
                }
            case nil:
                if conversation.tracked == nil { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .font(.callout)
        .padding(.horizontal, DraftSpace.margin)
        .padding(.bottom, conversation.failure == nil && conversation.tracked != nil ? 0 : 14)
    }

    /// What the person adds. The report above it stays as it was sent.
    @ViewBuilder private var replyMessage: some View {
        if canEdit {
            VStack(alignment: .leading, spacing: 14) {
                let comments = writing.commentCounts
                MessageBlocks(draft: draftBinding, comments: comments, prompt: "Reply", open: { opener($0) }) { after, text in
                    MessageEditor(text: text, draft: draftBinding, after: after, cursor: cursor, focusRequest: focusRequest,
                                  paste: pasteImages) { moveToGallery(after) }
                } actions: { actions($0) }
                AttachmentShelves(files: writing.files, placed: writing.document, comments: comments,
                                  open: { opener($0) }, remove: { file in writing.remove(file) },
                                  actions: { actions($0) }, detail: { AttachmentPreview(file: $0) })
                // Tapping below continues the message.
                Color.clear.frame(height: 80).contentShape(Rectangle())
                    .onTapGesture {
                        cursor.focus = writing.document.end
                        focusRequest += 1
                    }
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DraftSpace.margin).padding(.top, 14)
        } else {
            ThreadMessage(author: .person, date: nil, unconfirmed: true) { copy(of: writing) }
        }
    }

    /// What only matters when something needs looking up.
    @ViewBuilder private var details: some View {
        Section {
            if let id = report.frozen?.id { ReportReference(id: id) }
            if let answer { LabeledContent("Last answer", value: answer) }
            if let producer = report.producer { LabeledContent("Sent with", value: "\(producer.name) \(producer.version)") }
            if !report.files.isEmpty {
                DisclosureGroup("Checksums") {
                    ForEach(report.files) { file in
                        VStack(alignment: .leading) {
                            Text(verbatim: file.info.name).font(.caption)
                            Text(file.info.sha256).font(.caption2.monospaced()).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    /// Whether the receiver said where to follow this report.
    private var follows: Bool { report.delivered && (HouseholdReport(report) != nil || !household && report.receipt?.report != nil) }

    /// The report’s page, if it is a safe one to open.
    private var page: URL? {
        if household { return HouseholdReport(report)?.tracker }
        return conversation?.tracked?.page.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    private func openConversation() async {
        guard follows else { return }
        if conversation == nil {
            perform {
                let opened = try Conversation(report, in: library)
                conversation = opened
                saved = DraftSnapshot(opened.reply)
            }
        }
        await refresh()
    }

    private func refresh() async {
        await conversation?.load { try await followUp() }
        if household, conversation?.failure == .signIn { session.reset() }
        guard let tracked = conversation?.tracked, conversation?.failure == nil, let id = HouseholdReport(report)?.id else { return }
        if tracked.needsReply == true { session.waiting.insert(id) } else { session.waiting.remove(id) }
    }

    /// Follow the report as whoever sent it.
    private func followUp() async throws -> FollowUp {
        if let sent = HouseholdReport(report) {
            try await session.connect()
            guard let account = session.account else { throw Issue.signedOut }
            guard account.owns(sent.reporter) else { throw Issue.account }
            return FollowUp(address: sent.address(in: account.access.base), connection: account.access.connection(progress: progress))
        }
        guard let address = report.receipt?.report else { throw Issue.endpoint }
        let direct = Connection.app(progress: progress)
        guard report.sentAs != nil else { return FollowUp(address: address, connection: direct) }
        guard let known = signIns.find(for: address) else { throw Issue.signedOut }
        return FollowUp(address: address, connection: direct.signedIn(try await signIns.current(known.id)))
    }

    private func sendReply(confirmed: PendingSend? = nil) async {
        guard !busy, let conversation, !writing.isBlank else { return }
        busy = true
        problem = nil
        answer = nil
        status = "Sending"
        defer { busy = false }
        let draft = confirmed?.draft ?? conversation.reply
        do {
            // Without a description, nobody has said who can read it.
            var site = self.site ?? Site()
            if let own = conversation.tracked?.visibility { site.visibility = own }
            let place = SendPlace(name: report.destinationName, origin: try report.origin(), site: site)
            if confirmed == nil {
                let questions = try draft.questions(for: place, choices: choices, following: true)
                guard questions.isEmpty else {
                    pendingSend = PendingSend(draft: draft, place: place, site: site, signIn: nil, questions: questions)
                    return
                }
            }
            let outgoing = try await draft.outgoing(choices.rule(.location, for: place.key))
            let way = try await followUp()
            try await outgoing.reply(to: way.address, using: way.connection) { update in
                // If nothing arrived, the reply is still a draft with its originals.
                try conversation.record(update.frozen == nil ? draft : update)
                saved = DraftSnapshot(conversation.reply)
            }
            cursor.position = nil
            if let id = HouseholdReport(report)?.id { session.waiting.remove(id) }
        } catch {
            switch Conversation.failure(error) {
            case .signIn: problem = household && session.usesDevice ? Issue.unconfirmed.localizedDescription : "Sign in again to send this."
            case .gone: problem = "The receiver no longer has this report."
            case .otherAccount: problem = "This report was sent from another account."
            case .unavailable: problem = explain(error)
            }
            if household, Household.isLoginFailure(error) { session.reset() }
        }
        await refresh()
    }

    private func explain(_ error: Error) -> String {
        if let refused = error as? RefusedReport {
            answer = "HTTP \(refused.status)"
            return refused.status >= 500 ? "\(report.destinationName) has a problem right now." : "\(report.destinationName) didn’t accept this."
        }
        guard let failure = error as? URLError else { return error.localizedDescription }
        answer = failure.localizedDescription
        return failure.code == .notConnectedToInternet ? "This device is offline." : "Couldn’t reach \(report.destinationName)."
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
            if household { Label("Fulbloom household", systemImage: "house") }
            else if let name = site?.name { Text(verbatim: name) }
            Text(verbatim: report.destination).textSelection(.enabled)
            if !household, let site {
                VisibilityRow(visibility: site.visibility, trusted: choices.trusts(place?.key))
                if let privacy = site.privacy { Link("Privacy Policy", destination: privacy) }
            }
            if !locked, let place, place.takesTrust { TrustToggle(choices: choices, place: place) }
            if !locked, let producer = report.producer { LabeledContent("Sent with", value: "\(producer.name) \(producer.version)") }
            if household, !session.needsSignIn, !session.usesDevice { Label("Signed in", systemImage: "checkmark.circle") }
            if household { Link("Security & Privacy", destination: Household.origin.appending(path: "security")) }
        }
    }

    private var saveBundle: some View {
        Button("Save a Copy…", systemImage: "square.and.arrow.down") { Task { await export() } }
            .disabled(report.subject?.valid == false)
    }

    private func pasteImages(_ providers: [NSItemProvider]) {
        guard !busy, canEdit, !closing, !providers.isEmpty else { return }
        busy = true
        status = "Pasting images"
        Task {
            defer { busy = false }
            do {
                let files = try await writing.pastedImages(providers)
                guard !closing, canEdit else { return }
                let count = writing.files.count
                writing.files.append(contentsOf: files)
                placeAdded(from: count)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func autosave() {
        guard !closing, dirty else { return }
        let failure = "Couldn’t save this draft."
        do {
            try (report.delivered ? conversation?.store ?? library : library).keep(writing)
            saved = DraftSnapshot(writing)
            if problem == failure { problem = nil }
        } catch { problem = failure }
    }

    private func deleteDraft() {
        perform {
            if library.entries.contains(where: { $0.id == report.id }) { try library.delete(report.id) }
            closing = true
            dismiss()
        }
    }

    private func save(_ value: Report) throws {
        try library.save(value)
        saved = DraftSnapshot(value)
    }

    private func finish(_ value: Report) throws {
        try library.finish(value)
        saved = DraftSnapshot(value)
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { self.error = error.localizedDescription }
    }

    private func finishEmail() {
        perform {
            var copy = emailed ?? report
            emailed = nil
            try copy.markEmailed(contact: securityRoute?.email)
            try finish(copy)
            if let place { remember(place) }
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
        status = "Saving a copy"
        defer { busy = false }
        await suggestTitle()
        do {
            var copy = try await report.outgoing(locationRule)
            let title = try copy.written().fields["subject"]
            document = ExportDocument(bundle: try copy.archive(), title: title)
            report.exported = true
            exporting = true
        } catch { self.error = error.localizedDescription }
    }

    /// Look for the login service, and say where it is before anything opens.
    private func offerSignIn(refusal: RefusedReport? = nil) async {
        let address = household ? Household.origin.appending(path: "feedback") : site?.send?.url
        guard !busy, let address else { return }
        busy = true
        status = "Looking for the sign-in page"
        defer { busy = false }
        let identity = household ? Household.identity : site?.identity
        do {
            let service = try await LoginService.find(for: address, identity: identity, refusal: refusal, using: .app)
            offer = SignInOffer(service: service, place: household ? Household.name : site?.name ?? address.host() ?? "",
                                why: identity?.why)
        } catch SignInError.unavailable {
            error = "This destination asks who is writing, and this app can’t sign in there."
        } catch { self.error = error.localizedDescription }
    }

    private func signIn(_ offer: SignInOffer) async {
        guard !busy else { return }
        busy = true
        status = "Signing in"
        defer { busy = false }
        do {
            let request = try await offer.service.start(as: .ufb, using: .app)
            let returned = try await browser.authenticate(using: request.page, callbackURLScheme: request.returnScheme)
            let signIn = try await request.finish(returned, using: .app)
            try signIns.add(signIn)
            if household {
                try await session.verify(signIn)
                if report.delivered { await refresh() }
                return
            }
            if !locked {
                report.withholdsAccount = nil
                if report.from == Sender.anonymous { report.from = nil }
            }
            if let site { await identify(signIn, at: site) }
            if report.delivered { await refresh() }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
        } catch { self.error = error.localizedDescription }
    }

    /// Ask who is signed in, to show it in From. This tells the site nothing about the draft.
    private func identify(_ signIn: SignIn, at site: Site) async {
        guard let current = try? await signIns.current(signIn.id),
              let own = try? await site.personal(for: current, using: .app) else { return }
        signIns.name(signIn.id, person: own.person)
    }

    private func send(confirmed: PendingSend? = nil) async {
        if report.delivered { return await sendReply(confirmed: confirmed) }
        guard !busy else { return }
        let route = securityRoute
        if report.security, !locked, route?.sends != true {
            problem = route.map { $0.page == nil ? $0.message : "Open their page to report this." }
                ?? "Still looking for a private contact. Try again in a moment."
            return
        }
        guard locked || !sender.brokenPromise else {
            problem = Sender.brokenPromiseNote
            return
        }
        // Set when the site has to know who this is first.
        var asks = false
        var refusal: RefusedReport?
        let shown = signIn(for: site)?.id
        busy = true
        problem = nil
        answer = nil
        status = "Preparing feedback"
        do {
            if confirmed == nil { await suggestTitle() }
            let draft = confirmed?.draft ?? report
            if let address = draft.email ?? route?.email {
                let place = SendPlace(email: address)
                let outgoing = try await draft.outgoing(choices.rule(.location, for: place.key))
                guard let message = try outgoing.emailMessage(signature: draft.signature(), contact: route?.email) else { throw Issue.endpoint }
                let questions = confirmed == nil ? try draft.questions(for: place, choices: choices, megabytes: message.oversized) : []
                if questions.isEmpty {
                    emailed = outgoing
                    emailing = message
                } else { pendingSend = PendingSend(draft: draft, place: place, site: nil, signIn: nil, questions: questions) }
            } else if household {
                try await sendToHousehold(draft, confirmed: confirmed)
            } else {
                asks = try await !sendToSite(draft, confirmed: confirmed, route: route, shown: shown)
            }
        } catch Issue.account {
            session.reset()
            error = Issue.account.localizedDescription
        } catch SignInError.ended where !household {
            error = "Your sign-in here has ended. Sign in again to send this."
        } catch {
            if household, Household.isLoginFailure(error) {
                session.reset()
                self.error = (session.usesDevice ? Issue.unconfirmed : .signedOut).localizedDescription
                if !locked { perform { try save(report) } }
            } else if let refused = error as? RefusedReport {
                switch refused.status {
                case 404 where report.frozen == nil:
                    self.error = "This site doesn’t say where to send feedback. Try an email address."
                case 401:
                    asks = true
                    refusal = refused
                case 403:
                    let said = refused.detail.map { " It says: “\($0.prefix(300))”" } ?? ""
                    self.error = "This site didn’t accept feedback from \(shown == nil ? "you" : "this account")." + said
                default: self.error = explain(refused)
                }
                answer = "HTTP \(refused.status)"
            } else { self.error = explain(error) }
        }
        busy = false
        problem = error
        error = nil
        if asks { await offerSignIn(refusal: refusal) }
    }

    private var progress: @Sendable (Int, Int) -> Void {
        { sent, total in
            guard total > 0 else { return }
            Task { @MainActor in status = "Sending · \(sent * 100 / total)%" }
        }
    }

    /// Remember where feedback went. A report about a security problem leaves no trace here either.
    private func remember(_ place: SendPlace) {
        guard !report.security else { return }
        choices.record(place.key, name: place.name)
    }

    private func store(_ update: Report) throws {
        // Nothing arrived, so the draft is still there with its originals.
        guard update.frozen != nil else { return try save(report) }
        if update.delivered { try finish(update) } else { try save(update) }
        report = update
    }

    private func sendToHousehold(_ draft: Report, confirmed: PendingSend?) async throws {
        status = "Contacting Fulbloom"
        try await session.connect()
        guard let account = session.account else { throw Issue.signedOut }
        let connection = account.access.connection(progress: progress)
        let site: Site
        if let known = confirmed?.site { site = known } else { site = try await account.access.site(using: connection) }
        let place = SendPlace(name: draft.destinationName, origin: try draft.origin(), site: site)
        let questions = confirmed == nil ? try draft.questions(for: place, choices: choices) : []
        guard questions.isEmpty else {
            pendingSend = PendingSend(draft: draft, place: place, site: site, signIn: nil, questions: questions)
            return
        }
        try await draft.outgoing(choices.rule(.location, for: place.key))
            .send(to: site, using: connection, reporter: account.reporter(for: draft), checkpoint: store)
        remember(place)
        if !Task.isCancelled { confirmation.show(afterSaving: report) }
    }

    /// Returns false if the person has to sign in first.
    private func sendToSite(_ draft: Report, confirmed: PendingSend?, route: SecurityRoute?, shown: UUID?) async throws -> Bool {
        let origin = try draft.origin()
        status = "Contacting \(origin.host ?? "the site")"
        var site: Site
        if let known = confirmed?.site { site = known }
        else {
            site = try await Site.find(origin.absoluteString, using: .app)
            found = (origin.absoluteString, site)
        }
        if route == .usual, site.visibility != .private {
            foundSecurity = securitySite.map { ($0, .none) }
            error = "This site no longer says that feedback is private. Type an email address you trust, or save a copy."
            return true
        }
        if site.send == nil, let email = site.email {
            error = "This site takes feedback by email. Change the destination to \(email)."
            return true
        }
        var account = signIn(for: site)
        if site.identity?.required == true, account == nil { return false }
        // The site may have answered for the first time, or changed its mind. From has to show that first.
        guard locked || account?.id == (confirmed == nil ? shown : confirmed?.signIn) && !sender.brokenPromise else {
            error = "Check who this is from, then send again."
            return true
        }
        if let known = account {
            let current = try await signIns.current(known.id)
            account = current
            if let own = try? await site.personal(for: current, using: .app) {
                site = own
                signIns.name(current.id, person: own.person)
            }
        }
        let place = SendPlace(name: draft.destinationName, origin: origin, site: site)
        let questions = confirmed == nil ? try draft.questions(for: place, choices: choices) : []
        guard questions.isEmpty else {
            pendingSend = PendingSend(draft: draft, place: place, site: site, signIn: account?.id, questions: questions)
            return true
        }
        let outgoing = try await draft.outgoing(choices.rule(.location, for: place.key))
        let direct = Connection.app(progress: progress)
        func attempt() async throws {
            try await outgoing.send(to: site, using: account.map { direct.signedIn($0) } ?? direct,
                                 as: account.map { SentAs(signIn: $0.id, name: accountName($0)) }, checkpoint: store)
        }
        do { try await attempt() }
        catch let refusal as RefusedReport where refusal.status == 401 && account != nil {
            // The site can end a sign-in early. Renew it quietly, once.
            account = try await signIns.current(account!.id, renewing: true)
            try await attempt()
        }
        remember(place)
        if !Task.isCancelled { confirmation.show(afterSaving: report) }
        return true
    }
}


/// A check that lands with a small bounce and a tap in the hand.
private struct SentMark: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
            .scaleEffect(landed || still ? 1 : 0.4).opacity(landed || still ? 1 : 0)
            .accessibilityHidden(true)
            .sensoryFeedback(.success, trigger: landed)
            .onAppear { withAnimation(.bouncy(duration: 0.45, extraBounce: 0.15)) { landed = true } }
    }
}

/// A spinner and what it is waiting for, on one line.
struct TightProgress: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            configuration.label.font(.callout).foregroundStyle(.secondary).lineLimit(1)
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
