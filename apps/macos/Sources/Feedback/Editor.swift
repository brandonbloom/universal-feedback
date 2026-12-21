import SwiftUI
import ImageIO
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

    @Published var draft = Draft() { didSet { draftChanged() } }
    @Published var suggestion: String?
    var includesAppDetails: Bool {
        get { draft.app != nil }
        set { draft.app = newValue ? suggestion : nil }
    }

    var attachmentNotice: String? {
        let count = draft.files.count
        guard count > 0 else { return nil }
        let quantity = count == 1 ? "1 file" : "\(count) files"
        return "\(quantity) · Filenames and full contents are included unchanged."
    }

    @Published var report: Report?
    var launchPort: String?
    var approval: Approval?
    var didStartDraft: (() -> Void)?
    var didSend: ((Manifest) -> Void)?
    var approvesMessage: Bool {
        guard let approval else { return false }
        return receiver == approval.endpoint
    }

    @Published var port = "" {
        didSet {
            if !replacingDraft, hasDraft, draft.originalPort == nil, LocalTransport.endpoint(port: oldValue) != nil {
                draft.originalPort = oldValue
            }
            draftChanged()
        }
    }
    @Published var busy = false
    @Published var status = ""
    @Published var receipt: Receipt?
    @Published var sent = false
    @Published var destination: URL? { didSet { draftChanged() } }
    @Published var sendChecks: LocalSendChecks?

    let capture = CaptureSession()
    var titles = TitleSuggestions()

    func suggestTitle(whileBusy: Bool = false) async {
        let id = localID
        let message = draft.message
        guard (!busy || whileBusy), draft.title == nil, report == nil,
              let title = await titles.suggestion(for: message),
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
        } catch FeedbackError.invalid {
            status = "Write a message or choose a file."
        } catch { status = error.localizedDescription }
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
                status = ""
            } catch let error as Problem { status = error.localizedDescription }
            catch { status = "Could not read the selection. No files added." }
        }
        return true
    }

    func exportDraft(confirming screenshotID: UUID?) throws -> Draft {
        guard screenshotID == capture.automatic?.id else {
            throw Problem("Screenshot changed. Check the draft and try again.")
        }
        var copy = draft
        if let image = capture.automatic { try copy.addCaptured([image]) }
        return copy
    }

    func exportBundle(confirming screenshotID: UUID? = nil) async {
        guard !busy, !capture.active, !capture.preparing else { return }
        if let report { save(report); return }
        busy = true
        await suggestTitle(whileBusy: true)
        busy = false
        do { save(try exportDraft(confirming: screenshotID).review()) } catch { status = error.localizedDescription }
    }

    func save(_ report: Report) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FeedbackTitle.bundleFilename(report.manifest.subject, id: report.manifest.id)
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

    func sendDraft(transport: any Transport = LocalTransport(), confirmed: LocalSendChecks? = nil,
                   dismiss: () -> Void) async {
        guard !busy, !capture.active, !capture.preparing, let url = receiver else { return }
        if report == nil {
            busy = true
            await suggestTitle(whileBusy: true)
            do {
                let draftID = draft.id
                let screenshotID = capture.automatic?.id
                let candidate = try exportDraft(confirming: screenshotID)
                let snapshot = try candidate.review()
                let custom = url.port.map(String.init) != presetPort
                let changed = draft.originalPort.map { $0 != port } ?? false
                let name = receiverName
                let checks = try await Task.detached {
                    try LocalSendChecks(report: snapshot, endpoint: url, name: name,
                                        draftID: draftID, screenshotID: screenshotID, checkEvidence: custom || changed)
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
                if screenshotID != nil { draft = candidate }
                capture.dismissSuggestion()
                report = snapshot
                status = ""
            } catch {
                busy = false
                status = (error as? Problem)?.localizedDescription ?? "Check the message and attached files."
                return
            }
        }
        guard let report else { return }
        await sendReviewed(report, to: url, transport: transport, dismiss: dismiss)
    }

    func sendReviewed(_ report: Report, to url: URL, transport: any Transport = LocalTransport(),
                      dismiss: () -> Void) async {
        guard !busy, !sent, self.report?.manifest.id == report.manifest.id else { return }
        await send(report, to: url, transport: transport)
        guard sent else { return }
        if library != nil {
            guard await deleteDraft(localID) else {
                status = "Sent. Delete the saved local draft when storage is available."
                return
            }
        } else { reset() }
        dismiss()
    }

    func send(_ report: Report, to url: URL, transport: any Transport = LocalTransport()) async {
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
            try await report.send(using: Client(base: url, transport: transport)) { result in
                self.receipt = result
                self.status = "Transferring files…"
            }
            if let approval, approval.endpoint == url {
                try approval.record(report.manifest)
            }
            didSend?(report.manifest)
            status = "Sent."
            sent = true
        } catch FeedbackError.response(let code) {
            status = "Receiver returned HTTP \(code). Delivery unconfirmed."
        } catch let error as Problem { status = error.localizedDescription }
        catch { status = "Delivery unconfirmed. Check the receiver and retry." }
    }
}

struct Editor: View {
    @Environment(\.colorScheme) private var colors
    @ObservedObject var model: Composer
    let dismiss: () -> Void
    @State private var inspection: Evidence?
    @State private var exportScreenshot: UUID?

    @State private var showingSubject = false
    @State private var mediaOpen = true
    @State private var filesOpen = true
    @State private var appOpen = true
    @State private var annotating: Evidence?
    @State private var resolving = false
    @State private var includeScreenshot = false
    @State private var includeApp = false

    private var suggestedApp: String? { model.includesAppDetails ? nil : model.suggestion }
    private var pending: Bool { suggestedApp != nil || model.capture.automatic != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(nsImage: .feedbackMark).accessibilityHidden(true)
                Text(model.report == nil ? "Compose feedback" : "Delivery details")
                    .font(.title2.bold()).foregroundStyle(colors.feedbackForeground)
                Spacer()
                Button { Task { await model.newDraft() } } label: {
                    Label("New Draft", systemImage: "square.and.pencil")
                }
                .keyboardShortcut("n")
                .disabled(model.capture.active)
            }
            DestinationControl(model: model)
            if let report = model.report {
                if let title = report.manifest.subject { Text(verbatim: title).font(.title3.bold()) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(verbatim: report.manifest.message ?? "No message")
                        Divider()
                        LabeledContent("App", value: report.manifest.app ?? "Excluded")
                        ReportReference(id: report.manifest.id)
                        attachments
                    }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .padding(16)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator))
                if let receipt = model.receipt {
                    Text("Report received · \(receipt.received)").textSelection(.enabled)
                }
                Button("Edit") { model.edit() }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        messageCard
                        if !model.draft.files.isEmpty { attachments }
                        contextSection
                    }.padding(2)
                }
                if model.capture.active { CaptureControls(model: model) { inspection = $0 } }
            }
            Divider()
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    if model.approvesMessage {
                        Text("Codex can act on your message. Attachments are context only.")
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    } else if let endpoint = model.receiver, model.port != model.presetPort {
                        Text(verbatim: endpoint.absoluteString).monospaced().textSelection(.enabled)
                    } else if model.receiver == nil {
                        Text("Choose a destination to send, or save offline.")
                    }
                    if let producer = model.draft.producer {
                        Text("Reporting app · \(producer.name) \(producer.version)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Button {
                        if model.report == nil && pending {
                            includeScreenshot = false
                            includeApp = false
                            resolving = true
                        } else { send() }
                    } label: {
                        Label(model.destination == nil ? "Send" : "Retry",
                              systemImage: model.destination == nil ? "paperplane.fill" : "arrow.clockwise")
                            .fontWeight(.semibold)
                            .padding(.horizontal, 14)
                    }
                    .buttonStyle(SendSegmentStyle())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.sent || model.draft.title?.valid == false ||
                              model.receiver == nil || model.capture.preparing)
                    Rectangle().fill(colors.feedbackBackground.opacity(0.45)).frame(width: 1, height: 18)
                    Menu {
                        Button("Save Draft") { Task { await model.saveDraft(dismiss: dismiss) } }
                            .keyboardShortcut("s")
                            .disabled(!model.hasDraft || model.sent)
                        Button("Save Bundle…") {
                            if let image = model.capture.automatic { exportScreenshot = image.id }
                            else { Task { await model.exportBundle() } }
                        }
                        .disabled(model.capture.preparing || model.draft.title?.valid == false ||
                                  (!model.hasDraft && model.capture.automatic == nil))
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
                    Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
                    Button(checks.pendingScreenshot ? "Send with Screenshot" : "Send Anyway") { Task { await model.sendDraft(confirmed: checks, dismiss: dismiss) } }
                } message: { checks in Text(checks.message) }
            }
            if let error = model.draftError {
                Text(error).foregroundStyle(.red)
            }
            if !model.status.isEmpty {
                HStack {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.status)
                }
            }
        }
        .padding(20).frame(minWidth: 480, minHeight: 480)
        .background(colors.feedbackBackground)
        .disabled(model.busy)
        .task(id: model.draft.message) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            await model.suggestTitle()
        }
        .alert("Save bundle with screenshot?", isPresented: Binding(
            get: { exportScreenshot != nil }, set: { if !$0 { exportScreenshot = nil } }
        ), presenting: exportScreenshot) { id in
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Save with Screenshot…") { Task { await model.exportBundle(confirming: id) } }
        } message: { _ in
            Text("The bundle will include the suggested screenshot of your display. To leave it out, cancel and dismiss the suggestion.")
        }
        .sheet(isPresented: $resolving) { sendChoices }
        .sheet(item: $annotating) { file in
            MediaCommentEditor(target: file, files: model.draft.files) { notes in
                guard model.report == nil, !model.busy, model.draft.files.contains(where: { $0.id == file.id }) else {
                    throw Problem("Draft changed. Reopen the attachment.")
                }
                try model.draft.setComments(notes)
            }
        }
        .sheet(item: $inspection) { file in
            AttachmentInspection(artifact: file.artifact) { file.bytes }
        }
        .id(model.localID)
    }

    private var messageCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showingSubject || model.draft.title != nil {
                FeedbackTitleField(title: $model.draft.title)
                    .textFieldStyle(.plain).font(.title3.weight(.semibold))
                Divider()
            }
            MessageEditor(model: model)
                .accessibilityLabel("Feedback message")
                .frame(height: 110)
                .overlay(alignment: .topLeading) {
                    if model.draft.message.isEmpty {
                        Text("What happened?").foregroundStyle(.secondary).allowsHitTesting(false)
                    }
                }
            HStack {
                Menu("Add", systemImage: "plus") {
                    Button("Choose Files…", systemImage: "paperclip") { model.choose() }
                    CaptureMenu(model: model)
                }.fixedSize()
                if !showingSubject && model.draft.title == nil {
                    Button("Subject", systemImage: "plus") { showingSubject = true }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Spacer()
                if !model.draft.files.isEmpty {
                    Label("\(model.draft.files.count)", systemImage: "doc.on.doc")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Attachments: \(model.draft.files.count)")
                }
            }.disabled(model.capture.active)
        }
        .padding(14)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.separator))
    }

    private func send() { Task { await model.sendDraft(dismiss: dismiss) } }

    private var sendChoices: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Send checks").font(.title2.bold())
                Spacer()
                Button("Add all") { includeScreenshot = true; includeApp = true }
            }
            Text("Add any suggestions before sending?")
            if let file = model.capture.automatic, let image = NSImage(data: file.bytes) {
                HStack {
                    Toggle("Screenshot", isOn: $includeScreenshot)
                    Spacer()
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 165, height: 90)
                }
            }
            if let context = suggestedApp {
                Toggle(isOn: $includeApp) { Text(verbatim: context) }
            }
            HStack {
                Spacer()
                Button("Cancel") { resolving = false }.keyboardShortcut(.cancelAction)
                Button("Send") {
                    resolving = false
                    guard !model.busy, model.report == nil else { return }
                    if model.capture.automatic != nil {
                        if includeScreenshot {
                            model.capture.addSuggestion(to: model)
                            guard model.capture.choice == .included else { return }
                        } else { model.capture.excludeSuggestion(from: model) }
                    }
                    if suggestedApp != nil {
                        if includeApp { model.includesAppDetails = true }
                        else { model.suggestion = nil }
                    }
                    send()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 400)
    }

    @ViewBuilder private var contextSection: some View {
        if let app = model.draft.app {
            DisclosureGroup("App details", isExpanded: $appOpen) {
                HStack {
                    Text(verbatim: app)
                    Spacer()
                    Button("Remove app details", systemImage: "xmark") { model.includesAppDetails = false }
                        .labelStyle(.iconOnly).help("Remove app details")
                }
            }
        }
        if !model.capture.active, pending || model.capture.preparing || model.capture.notice != nil {
            VStack(alignment: .leading, spacing: 8) {
                if pending {
                    HStack {
                        Text("Suggestions").font(.headline)
                        Spacer()
                        if suggestedApp != nil && model.capture.automatic != nil {
                            Button("Add all") {
                                model.capture.addSuggestion(to: model)
                                if model.capture.choice == .included { model.includesAppDetails = true }
                            }
                        }
                    }
                }
                CaptureControls(model: model) { inspection = $0 }
                if let app = suggestedApp {
                    HStack {
                        Text(verbatim: app).foregroundStyle(.secondary)
                        Spacer()
                        Button("Add app details", systemImage: "plus") { model.includesAppDetails = true }
                            .help("Add app details")
                        Button("Dismiss app details", systemImage: "xmark") { model.suggestion = nil }
                            .help("Dismiss app details")
                    }.labelStyle(.iconOnly)
                }
            }
            .padding(10)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var attachments: some View {
        let media = model.draft.files.filter(\.isMedia)
        let files = model.draft.files.filter { !$0.isMedia }
        return VStack(alignment: .leading, spacing: 10) {
            if !media.isEmpty {
                DisclosureGroup("Media (\(media.count))", isExpanded: $mediaOpen) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: media.count == 1 ? 320 : 185))], spacing: 12) {
                        ForEach(media) { file in
                            VStack(alignment: .leading) {
                                preview(file)
                                fileRow(file)
                            }
                        }
                    }
                }
            }
            if !files.isEmpty {
                DisclosureGroup("Files (\(files.count))", isExpanded: $filesOpen) {
                    ForEach(files) { file in fileRow(file) }
                }
            }
            if let notice = model.attachmentNotice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func fileRow(_ file: Evidence) -> some View {
        HStack {
            if !file.isMedia { Image(systemName: "doc").foregroundStyle(.secondary) }
            Button { inspection = file } label: {
                Text(verbatim: file.info.name).lineLimit(1).truncationMode(.middle)
            }.buttonStyle(.plain)
            Spacer(minLength: 0)
            Text(file.bytes.count.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary)
            Menu {
                Button("Inspect…") { inspection = file }
                if model.report == nil {
                    if file.isMedia || file.info.mediaType.hasPrefix("audio/") {
                        Button("Annotate…", systemImage: "pencil.tip") { annotating = file }
                    }
                    Button("Remove", role: .destructive) {
                        do {
                            try model.draft.removeWithComments(file)
                            if file.id == model.capture.suggestion?.id { model.capture.dismissSuggestion() }
                        } catch { model.status = error.localizedDescription }
                    }
                }
            } label: { Label("Actions for \(file.info.name)", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.disabled(model.capture.active)
    }

    @ViewBuilder private func preview(_ file: Evidence) -> some View {
        if file.isRecording { RecordingPreview(file: file) }
        else if file.info.mediaType.hasPrefix("image/"),
                let source = CGImageSourceCreateWithData(file.bytes as CFData, nil),
                let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 960
                ] as CFDictionary) {
            Button { inspection = file } label: {
                Image(thumbnail, scale: 2, label: Text(verbatim: file.info.name))
                    .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 230)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Enlarge image")
            .disabled(model.capture.active)
        } else {
            Image(systemName: file.info.mediaType.hasPrefix("video/") ? "video" : "photo")
                .font(.title).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 85)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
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

    var body: some View {
        HStack(spacing: 8) {
            Text("To").foregroundStyle(.secondary)
            if model.destination != nil {
                Label(model.receiverName, systemImage: "lock.fill").font(.headline)
            } else {
                Menu {
                    if let preset = model.presetPort {
                        Button {
                            model.usePreset()
                        } label: {
                            Label(model.presetName, systemImage: model.port == preset ? "checkmark" : "desktopcomputer")
                        }
                    }
                    Button("Custom local receiver…") {
                        customPort = model.port == model.presetPort ? "" : model.port
                        customizing = true
                    }
                } label: {
                    Label(model.receiver == nil ? "Choose destination" : model.receiverName, systemImage: "desktopcomputer")
                        .fontWeight(.semibold)
                }
                .fixedSize()
                .accessibilityLabel("Destination")
                .accessibilityValue(model.receiverName)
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
                            .disabled(LocalTransport.endpoint(port: customPort) == nil)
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
