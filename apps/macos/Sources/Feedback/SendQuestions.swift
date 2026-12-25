import Foundation
import UFB

/// Something only the person can say before a draft leaves this Mac.
enum SendQuestion: Hashable, Sendable {
    /// A receiver the person hasn’t trusted would get files or app details.
    case place(String)
    case missing(MissingAttachment)
    /// The value itself, because the person typed it.
    case secret(String)
    /// A text file that may hold a password or key.
    case secretFile(String)
    /// An email address, on its way to a receiver the person hasn’t trusted.
    case address
    case app(String)
    case locations([String])
    case size(megabytes: Int)
    /// The mail app opens without these files.
    case unattached([String])
}

/// Every question for one Send. An answer counts only for the draft, place and questions it was given for.
struct LocalSendChecks: Equatable, Identifiable {
    /// The draft in the form.
    var id: UUID
    let endpoint: URL
    let questions: [SendQuestion]
    /// The suggested screenshot, if the message mentions one and nobody has decided about it.
    let screenshotID: UUID?
    var offersScreenshot: Bool { screenshotID != nil }

    var missing: MissingAttachment? { Self.missing(in: questions) }

    private static func missing(in questions: [SendQuestion]) -> MissingAttachment? {
        for case .missing(let kind) in questions { return kind }
        return nil
    }

    init?(id: UUID, endpoint: URL, questions: [SendQuestion], screenshotID: UUID?) {
        guard !questions.isEmpty else { return nil }
        self.id = id
        self.endpoint = endpoint
        self.questions = questions
        self.screenshotID = [.screenshot, .both].contains(Self.missing(in: questions)) ? screenshotID : nil
    }

    func matches(_ draft: UUID, _ endpoint: URL) -> Bool { id == draft && self.endpoint == endpoint }

    /// Whether these answers settle what a later look at the draft asks.
    func settles(_ later: LocalSendChecks) -> Bool {
        matches(later.id, later.endpoint) && screenshotID == later.screenshotID
            && Set(later.questions).isSubset(of: questions)
    }
}

/// What the panel’s controls say.
struct SendAnswers: Equatable {
    var keptSecrets: Set<String> = []
    var includesApp = true
    var includesLocations = false
    /// Rules to change for this place from now on.
    var remembered: Set<RuleKind> = []
    var trusts = false
}

extension ReviewedDraft {
    /// Questions about what the report says, wherever it goes.
    /// - Parameters:
    ///   - kept: Values that the person already chose to keep.
    ///   - place: The address to show, if the person hasn’t trusted it.
    ///   - mayAddApp: Whether another question can still add the app.
    ///   - checksAddresses: Whether an email address in the report is worth a question.
    func questions(kept: Set<String>, place: String? = nil, mayAddApp: Bool = false, checksAddresses: Bool = false, checksFiles: Bool = true) -> [SendQuestion] {
        var questions = [SendQuestion]()
        if let place, !draft.files.isEmpty || draft.app != nil || mayAddApp { questions.append(.place(place)) }
        if let missing = MissingAttachment.check(message: draft.message, mediaTypes: draft.files.map(\.info.mediaType)) {
            questions.append(.missing(missing))
        }
        questions += draft.secrets.filter { !kept.contains($0) }.map(SendQuestion.secret)
        guard checksFiles || checksAddresses else { return questions }
        let findings = report.screened().findings
        for file in draft.files where checksFiles {
            guard let path = draft.paths[file.id], findings[path]?.contains(where: { $0 != "email" }) == true else { continue }
            questions.append(.secretFile(file.info.name))
        }
        if checksAddresses, findings.values.contains(where: { $0.contains("email") }) { questions.append(.address) }
        return questions
    }
}

extension Composer {
    /// The key for what this Mac remembers about the place in To.
    var placeID: String? {
        email.map(KnownDestination.id(email:)) ?? receiver?.absoluteString
    }

    func rule(_ kind: RuleKind) -> Choice { choices.rule(kind, for: placeID) }

    /// What the report says about the app: the person’s choice for this draft, or else the rule.
    var includedApp: SelectedApp? {
        draft.app ?? (!dismissedApp && rule(.app) == .always ? suggestion : nil)
    }

    var asksAboutApp: Bool {
        suggestion != nil && draft.app == nil && !dismissedApp && rule(.app) == .ask
    }

    func keepsLocation(_ file: Evidence) -> Bool { draft.keepsLocation[file.id] ?? (rule(.location) == .always) }

    private var undecidedLocations: [Evidence] {
        guard rule(.location) == .ask else { return [] }
        return draft.files.filter { draft.keepsLocation[$0.id] == nil && PhotoLocation.isIn($0) }
    }

    /// Photos that leave without their location.
    private var strippedFiles: Set<UUID> {
        Set(draft.files.filter { PhotoLocation.isIn($0) && !keepsLocation($0) }.map(\.id))
    }

    /// The report as the draft and the rules make it.
    func reviewed() throws -> ReviewedDraft {
        try draft.outgoing(app: includedApp, withoutLocation: strippedFiles).review()
    }

    /// The same, away from the main thread, since photos can be large.
    func reviewedInBackground() async throws -> ReviewedDraft {
        let draft = draft, app = includedApp, stripped = strippedFiles
        return try await Task.detached { try draft.outgoing(app: app, withoutLocation: stripped).review() }.value
    }

    /// Questions that a rule asks for.
    var ruleQuestions: [SendQuestion] {
        var questions = [SendQuestion]()
        if asksAboutApp, let suggestion { questions.append(.app(suggestion.text)) }
        let photos = undecidedLocations
        if !photos.isEmpty { questions.append(.locations(photos.map(\.info.name))) }
        return questions
    }

    /// Apply the panel’s answers. Returns what to send with, or nil if the draft or place changed meanwhile.
    func answer(_ checks: LocalSendChecks, with answers: SendAnswers) -> LocalSendChecks? {
        sendChecks = nil
        guard !busy, report == nil, let endpoint = checkedEndpoint, checks.matches(draft.id, endpoint), let placeID else {
            status = "The draft or destination changed. Check it and send again."
            return nil
        }
        let name = destinationText
        for question in checks.questions {
            switch question {
            case .secret(let value):
                if answers.keptSecrets.contains(value) { keptSecrets.insert(value) } else { removeSecret(value) }
            case .app:
                includesAppDetails = answers.includesApp
                if answers.remembered.contains(.app) {
                    choices.setRule(answers.includesApp ? .always : .never, .app, for: placeID, name: name)
                }
            case .locations:
                for file in undecidedLocations { draft.keepsLocation[file.id] = answers.includesLocations }
                if answers.remembered.contains(.location) {
                    choices.setRule(answers.includesLocations ? .always : .never, .location, for: placeID, name: name)
                }
            case .place:
                if answers.trusts { choices.setTrust(true, for: placeID, name: name) }
            default: break
            }
        }
        var settled = checks
        settled.id = draft.id
        return settled
    }

    /// Where the draft goes, as the checks name it.
    var checkedEndpoint: URL? { email.flatMap { URL(string: "mailto:" + $0) } ?? receiver }

    /// Whether to go on. If not, the panel or the status says why.
    func passes(_ checks: LocalSendChecks?, confirmed: LocalSendChecks?, endpoint: URL) -> Bool {
        if let checks, confirmed?.settles(checks) != true {
            sendChecks = checks
            return false
        }
        sendChecks = nil
        if let confirmed, !confirmed.matches(draft.id, endpoint) {
            status = "The draft or destination changed. Check it and send again."
            return false
        }
        return true
    }

    /// Remember where feedback went. A security report leaves no trace here either.
    func remember(_ reviewed: ReviewedDraft) {
        guard !reviewed.draft.security, question == nil, let placeID else { return }
        choices.record(placeID, name: destinationText)
    }
}
