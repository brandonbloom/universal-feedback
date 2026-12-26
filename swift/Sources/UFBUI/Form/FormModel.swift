import SwiftUI
import UFB

/// What the app decides about its form.
struct FormOptions {
    var visibility: Site.Visibility?
    var notice: String?
    /// Nil where the app can’t send, so the form saves.
    var send: SendFeedback?
}

/// The form while it’s open.
@MainActor final class FormModel: ObservableObject, Identifiable {
    private static let unsaved = "Couldn’t save this draft."

    let options: FormOptions
    private let store: FormStore
    private let titles: TitleSuggestions
    @Published var draft: FormDraft {
        didSet { if problem != nil, !busy { problem = nil } }
    }
    /// A picture of the app that nobody has added yet. It never goes along by itself, and the saved draft leaves it out.
    @Published private(set) var screenshot: Attachment?
    @Published private(set) var dismissedScreenshot = false
    /// Waits for the person’s answers.
    @Published var questions: [SendQuestion]?
    /// What the confirmation says.
    @Published private(set) var sent: String?
    private var closed = false

    #if os(iOS)
    let tools: DraftTools
    var cursor: MessageCursor { tools.cursor }
    var busy: Bool { get { tools.busy } set { tools.busy = newValue } }
    var status: String { get { tools.status } set { tools.status = newValue } }
    var problem: String? { get { tools.problem } set { tools.problem = newValue } }
    #else
    let cursor: MessageCursor
    @Published var busy = false
    @Published var status = ""
    @Published var problem: String?
    @Published var receivingFiles = false
    #endif

    init(details: KeyValuePairs<String, String> = [:], screenshot: Data? = nil, options: FormOptions = FormOptions(),
         store: FormStore = .app, titles: TitleSuggestions? = nil) {
        self.options = options
        self.store = store
        self.titles = titles ?? TitleSuggestions()
        let draft = store.load() ?? FormDraft(details: details)
        self.draft = draft
        #if os(iOS)
        tools = DraftTools(draft)
        #else
        cursor = MessageCursor(focus: draft.isEmpty ? MessagePosition() : nil)
        #endif
        self.screenshot = screenshot.map {
            Attachment(info: FileInfo(name: "Screenshot.png", mediaType: "image/png", data: $0), bytes: $0)
        }
        // A draft that has one already offers another under Add.
        dismissedScreenshot = draft.files.contains { $0.info.name.hasPrefix("Screenshot") }
    }

    // MARK: What the form shows

    /// What the questions call the place where feedback goes.
    static var appName: String {
        let bundle = Bundle.main
        return ["CFBundleDisplayName", "CFBundleName"].lazy.compactMap { bundle.object(forInfoDictionaryKey: $0) as? String }.first
            ?? ProcessInfo.processInfo.processName
    }

    var notice: String? { options.notice ?? (options.visibility == .public ? "Anyone can read this report." : nil) }
    var saves: Bool { options.send == nil }
    var isReady: Bool { !draft.isEmpty && draft.subject?.valid != false && !busy }
    var canSaveCopy: Bool { isReady }

    var offersScreenshot: Bool { screenshot != nil && !dismissedScreenshot }

    var fileMarks: FileMarks {
        FileMarks { [weak self] id in
            guard let self, let file = draft.files.first(where: { $0.id == id }), PhotoLocation.isIn(file) else { return nil }
            return AnyView(LocationMark(keeps: Binding { self.draft.keepsLocation(file, rule: .never) } set: {
                self.draft.keepsLocation = (self.draft.keepsLocation ?? [:]).merging([id: $0]) { $1 }
            }))
        }
    }

    // MARK: Files

    // One picture continues the story where the person is writing.
    func add(_ files: [Attachment]) {
        draft.files += files
        if files.count == 1 { cursor.focus = draft.place(files[0], at: cursor.position) }
    }

    func addScreenshot() {
        guard let file = screenshot else { return }
        do {
            // Checks the size like any other file.
            var checked = draft
            try checked.attach(file.bytes, name: file.info.name, type: file.info.mediaType)
            screenshot = nil
            add(Array(checked.files.suffix(1)))
        } catch { problem = error.localizedDescription }
    }

    func dismissScreenshot() { dismissedScreenshot = true }

    // MARK: Keeping

    /// Call this once the person pauses.
    func save() async {
        guard !closed else { return }
        do {
            if draft.isBlank { try await store.delete() } else { try await store.save(draft) }
            if problem == Self.unsaved { problem = nil }
        } catch { if !closed { problem = Self.unsaved } }
    }

    func delete() async {
        closed = true
        try? await store.delete()
    }

    func suggestTitle() async {
        let message = draft.message
        // A report that may have arrived keeps its ID only while nothing changes.
        guard draft.subject == nil, !draft.tried, let title = await titles.suggestion(for: MessageDocument.words(message)),
              !Task.isCancelled, draft.subject == nil, !draft.tried, draft.message == message else { return }
        draft.subject = title
    }

    /// The report as a file, for the person to keep.
    func copy() async -> (bundle: Data, title: String?)? {
        guard !busy else { return nil }
        busy = true
        status = "Saving a copy"
        defer { busy = false }
        await suggestTitle()
        do {
            let report = try await draft.outgoing()
            return (try report.archive(), report.fields["subject"])
        } catch {
            problem = Self.explain(error)
            return nil
        }
    }

    // MARK: Sending

    private func check() throws -> [SendQuestion] {
        let findings = try draft.written(id: UUID(), fields: [:]).screened().findings
        var questions = [SendQuestion]()
        if options.visibility == .public { questions.append(.site(.public, to: nil)) }
        questions += draft.contentQuestions(findings)
        if options.visibility == .public, findings.values.contains(where: { $0.contains("email") }) { questions.append(.address) }
        return questions
    }

    /// - Parameter answers: What the person said about ``questions``. Nil asks them.
    func submit(_ answers: SendAnswers? = nil) async {
        guard let send = options.send, isReady else { return }
        let asked = questions ?? []
        questions = nil
        problem = nil
        busy = true
        status = "Sending"
        do {
            await suggestTitle()
            if let answers {
                for case .secret(let value) in asked {
                    if answers.keptSecrets.contains(value) { draft.keepSecret(value) } else { draft.removeSecret(value) }
                }
            } else {
                let found = try check()
                guard found.isEmpty else {
                    busy = false
                    questions = found
                    return
                }
            }
            let report = try await draft.outgoing()
            draft.willSend()
            // If the app quits now, the next try is still the same report.
            try? await store.save(draft)
            let delivery = try await send(report)
            guard delivery.missing.isEmpty else { throw Unfinished() }
            await delete()
            let ref = delivery.ref ?? "Feedback"
            sent = "\(ref.hasPrefix("#") ? "Feedback " : "")\(ref) sent"
            busy = false
        } catch {
            busy = false
            problem = Self.explain(error)
        }
    }

    private struct Unfinished: Error {}

    private static func explain(_ error: Error) -> String {
        switch error {
        case is InvalidReport, is FormProblem, is PhotoLocation.Failure: error.localizedDescription
        case let refusal as RefusedReport where refusal.status < 500: "\(appName) didn’t accept this."
        case is RefusedReport: "\(appName) has a problem right now."
        case let error as URLError where error.code == .notConnectedToInternet: "This device is offline."
        case is URLError: "Couldn’t send."
        // The app’s own words, such as where it couldn’t save the report.
        case let error as LocalizedError: error.errorDescription ?? "Couldn’t send."
        default: "Couldn’t send."
        }
    }
}
