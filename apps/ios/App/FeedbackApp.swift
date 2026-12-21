import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UFB

@main struct FeedbackApp: App {
    @AppStorage("householdDestination") private var useHousehold = false
    @State private var session = HouseholdSession()
    @State private var library = Library()
    @State private var selected: Report?
    @State private var deleting: Entry?
    @State private var error: String?

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List(library.entries) { entry in
                    Button {
                        do { selected = try library.load(entry.id) }
                        catch { self.error = error.localizedDescription }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.title).lineLimit(2).foregroundStyle(.primary)
                            HStack {
                                Text(entry.status)
                                Spacer()
                                Text(entry.modified, style: .date).foregroundStyle(.secondary)
                            }.font(.caption)
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { deleting = entry }
                    }
                }
                .overlay {
                    if library.entries.isEmpty {
                        ContentUnavailableView("No feedback yet", systemImage: "tray",
                            description: Text("Write a note or pick a file. Drafts stay on this device."))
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
                    Button { selected = Report(destination: useHousehold ? Household.origin.absoluteString : "") } label: {
                        Label("New feedback", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large).padding()
                }
                .task {
                    do { try library.reload() }
                    catch { self.error = error.localizedDescription }
                }
                .sheet(item: $selected) { report in
                    Editor(report: report, library: library, session: session)
                }
                .confirmationDialog("Delete only the local copy?", isPresented: .presenting($deleting),
                                    titleVisibility: .visible, presenting: deleting) { entry in
                    Button("Delete", role: .destructive) {
                        do { try library.delete(entry.id) }
                        catch { self.error = error.localizedDescription }
                    }
                }
                .failure($error)
            }
        }
    }
}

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

struct Editor: View {
    @State var report: Report
    let library: Library
    let session: HouseholdSession
    @AppStorage("householdDestination") private var useHousehold = false
    @State private var signingIn = false
    @State private var customOrigin = ""

    private var household: Bool { Household.matches(try? report.origin()) }
    @Environment(\.dismiss) private var dismiss
    @State private var sendChecks: SendChecks?
    @State private var picker = false
    @State private var photo: PhotosPickerItem?
    @State private var document: ExportDocument?
    @State private var exporting = false
    @State private var titles = TitleSuggestions()
    @State private var busy = false
    @State private var status = ""
    @State private var error: String?

    private var locked: Bool { report.frozen != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Message") {
                    if locked {
                        if let title = report.frozen?.title { Text(verbatim: title).font(.headline) }
                    } else {
                        FeedbackTitleField(title: $report.subject)
                    }
                    if locked {
                        Text((try? report.declaration().message) ?? "Files only").textSelection(.enabled)
                    } else {
                        TextField("What happened?", text: $report.message, axis: .vertical)
                            .lineLimit(4...12)
                    }
                }
                Section {
                    ForEach(report.files) { file in
                        VStack(alignment: .leading) {
                            AttachmentPreview(file: file)
                            Text(file.info.name)
                            Text("\(file.info.mediaType) · \(file.info.size) bytes").font(.caption)
                            Button("Save file…", systemImage: "square.and.arrow.down") {
                                document = ExportDocument(file: file)
                                exporting = true
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Save file, \(file.info.name)")
                            if locked {
                                Text(file.info.sha256).font(.caption2.monospaced()).textSelection(.enabled)
                            } else {
                                Button("Remove", role: .destructive) {
                                    report.files.removeAll { $0.id == file.id }
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                    if !locked {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("Choose photo", systemImage: "photo")
                        }
                        Button("Choose file", systemImage: "paperclip") { picker = true }
                    }
                } header: {
                    if !report.files.isEmpty { Text("Attachments (\(report.files.count))") }
                } footer: {
                    if !report.files.isEmpty {
                        Text("Filenames and contents are included unchanged. Check for private details such as location metadata.")
                    }
                }
                destination
                if let receipt = report.receipt {
                    Section("Receipt") {
                        Text(receipt.id.uuidString).textSelection(.enabled)
                        Text(receipt.received)
                        Text(report.delivered ? "Sent" : "Accepted · files pending")
                    }
                }
                if busy {
                    ProgressView { Text(status) }
                }
                if !busy && !report.delivered && (!household || session.signedIn) {
                    Section {
                        Button(locked ? "Retry delivery" : "Send") {
                            if let checks = report.sendChecks {
                                sendChecks = checks
                            } else {
                                Task { await send() }
                            }
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(report.subject?.valid == false)
                        .sendChecksAlert($sendChecks) { Task { await send() } }
                    } footer: {
                        Text("Sending includes the title, message, selected files and their declarations, reporting app and version when shown, report ID and protocol version. It locks this copy for retries.")
                    }
                }
                Button("Save bundle…") { Task { await export() } }
                    .disabled(report.subject?.valid == false)
                if locked && !busy {
                    Button("Copy to new draft", systemImage: "doc.on.doc") {
                        perform {
                            let draft = Report(subject: report.subject, message: report.message, files: report.files.map {
                                let info = Artifact(name: $0.info.name, mediaType: $0.info.mediaType, data: $0.bytes)
                                return Attachment(info: info, bytes: $0.bytes)
                            })
                            try library.save(draft)
                            titles.clear()
                            report = draft
                        }
                    }
                }
            }
            .disabled(busy)
            .task(id: report.message) {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                await suggestTitle()
            }
            .navigationTitle(report.delivered ? "Sent" : locked ? "Delivery details" : "Draft")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locked ? "Done" : "Cancel") {
                        dismiss()
                    }.disabled(busy)
                }
                if !locked {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save draft") { perform { try library.save(report); dismiss() } }.disabled(busy)
                    }
                }
            }
            .fileExporter(isPresented: $exporting, document: document, contentType: document?.type ?? .data,
                          defaultFilename: document?.filename) { result in
                document = nil
                if case .failure(let failure) = result { error = failure.localizedDescription }
            }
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
                        guard let data = try await item.loadTransferable(type: Data.self),
                              let source = CGImageSourceCreateWithData(data as CFData, nil),
                              let identifier = CGImageSourceGetType(source),
                              let type = UTType(identifier as String) else { throw Issue.file }
                        try report.attach(data, name: "Photo.\(type.preferredFilenameExtension ?? "img")",
                                          type: type.preferredMIMEType ?? "application/octet-stream")
                    } catch { self.error = error.localizedDescription }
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
        }.interactiveDismissDisabled(!locked || busy)
    }

    private var destination: some View {
        Section {
            if let producer = report.producer {
                LabeledContent("Reporting app", value: "\(producer.name) \(producer.version)")
            }
            if household {
                Label("Fulbloom household", systemImage: "house")
                Text(verbatim: report.destination).textSelection(.enabled)
                if session.signedIn {
                    Label("Signed in", systemImage: "checkmark.circle")
                } else if !report.delivered {
                    Button("Sign in to Fulbloom") {
                        perform {
                            try library.save(report)
                            signingIn = true
                        }
                    }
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
            Text("Destination")
        } footer: {
            if household {
                Text("Fulbloom stores your report and files in the cloud for delivery to the household Mac. The collector can identify your account.")
            } else if !locked {
                Text("Choose Fulbloom for this and future drafts, or enter your own HTTPS destination.")
            }
        }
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
            let title = try report.declaration().title
            document = ExportDocument(bundle: try report.archive(), title: title)
            exporting = true
        }
    }

    private func send() async {
        guard !busy, !report.delivered else { return }
        busy = true
        status = "Preparing feedback"
        await suggestTitle()
        status = "Contacting receiver"
        defer { busy = false }
        do {
            let transport: any Transport
            let account = household ? session.account : nil
            if household {
                guard let account else { throw FeedbackError.response(401) }
                transport = account.transport
            } else {
                transport = DirectTransport()
            }
            try await report.send(transport: transport, reporter: account?.reporter) { update in
                try library.save(update)
                report = update
            } progress: { name, bytes in
                Task { @MainActor in status = "\(name) · \(bytes) bytes acknowledged" }
            }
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
