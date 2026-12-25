import SwiftUI
import UFB

/// What the person decided about likely passwords and keys in a draft.
/// It is never written to disk, so a removed value is gone once the draft closes.
struct Secrecy: Codable {
    var kept = Set<String>()
    var removals = Removals()

    private enum Nothing: CodingKey {}

    init() {}
    init(from decoder: Decoder) {}
    func encode(to encoder: Encoder) { _ = encoder.container(keyedBy: Nothing.self) }
}

/// Where a draft is about to go.
struct SendPlace: Equatable {
    let name: String
    /// What this device remembers the place by.
    let key: String
    let visibility: Site.Visibility?
    /// Another host that the site sends feedback to.
    var forwards: String?
    var isEmail = false

    init(email: String) {
        name = email
        key = KnownDestination.id(email: email)
        visibility = nil
        isEmail = true
    }

    init(name: String, origin: URL, site: Site) {
        self.name = name
        // The household’s tracker is private, whether or not it answers.
        let household = Household.matches(origin), send = household ? nil : site.send?.url
        visibility = household ? .private : site.visibility
        key = KnownDestination.id(site: household ? Household.origin : origin, send: send, visibility: visibility)
        if let host = send?.host(), host.lowercased() != origin.host()?.lowercased() { forwards = host }
    }

    /// The site shares reports with people the person didn’t pick, or doesn’t say.
    var isOpen: Bool { !isEmail && visibility != .private }
    /// Whether the person can say that the place is fine.
    var takesTrust: Bool { isOpen || forwards != nil }
}

extension KnownDestination {
    /// Who can read a report is part of the key, so a site that changes its mind is a new place.
    /// - Parameter send: Where the site’s feedback goes, if it says so.
    static func id(site: URL, send: URL? = nil, visibility: Site.Visibility?) -> String {
        var parts = URLComponents()
        parts.scheme = site.scheme?.lowercased()
        parts.host = site.host()?.lowercased()
        parts.port = site.port
        if let host = send?.host()?.lowercased(), host != parts.host { parts.queryItems = [URLQueryItem(name: "to", value: host)] }
        parts.fragment = visibility?.rawValue
        return parts.string ?? site.absoluteString
    }

    /// Who can read what goes there. Nil where nobody has said.
    var visibility: Site.Visibility? { URL(string: id)?.fragment.flatMap(Site.Visibility.init) }

    var place: SendPlace? {
        guard icon != .email, let url = URL(string: id) else { return nil }
        let host = URLComponents(string: id)?.queryItems?.first { $0.name == "to" }?.value
        var site = Site()
        site.visibility = visibility
        site.send = host.flatMap { URL(string: "https://" + $0) }.map { Site.Destination(url: $0) }
        return SendPlace(name: name, origin: url, site: site)
    }

    /// The same place, for To. A bare domain there means HTTPS.
    var destination: String { icon == .email ? name : String(id.prefix { $0 != "?" && $0 != "#" }) }
}

@MainActor extension Choices {
    /// The person’s own choices, or made-up ones while trying things out.
    static let app: Choices = {
        #if DEBUG
        if Samples.requested { return .sample }
        #endif
        return Choices(.standard)
    }()

    /// Start with the people that older versions of the app sent to. Those didn’t note who could read a site.
    func learn(from library: Library) {
        guard isNew else { return }
        for entry in library.entries where entry.delivered {
            guard let report = try? library.load(entry.id), !report.security else { continue }
            if let email = report.email {
                record(KnownDestination.id(email: email), name: email, at: report.modified)
            } else if let origin = try? report.origin(), Household.matches(origin) {
                let place = SendPlace(name: Household.name, origin: origin, site: Site())
                record(place.key, name: place.name, at: report.modified)
            }
        }
    }
}

extension Report {
    /// Values from everything the person typed.
    var secrets: [String] {
        let document = document
        return Secrets.values(in: [subject?.value ?? "", document.opening] + document.blocks.map(\.text) + [from ?? ""] + notes.map(\.comment))
    }

    /// What a mark in the message replaced, if this device still knows.
    func original(at location: Int, after id: UUID?) -> String? {
        let index = index(ofMarkAt: location, after: id), originals = secrecy?.removals.originals ?? []
        return originals.indices.contains(index) ? originals[index] : nil
    }

    /// Takes a value out of everything the person typed.
    mutating func removeSecret(_ value: String) {
        guard !value.isEmpty, !Secrets.mark.contains(value) else { return }
        for id in [nil] + document.blocks.map({ Optional($0.id) }) {
            while true {
                let text = document.text(after: id) as NSString, range = text.range(of: value)
                guard range.location != NSNotFound else { break }
                setText(text.replacingCharacters(in: range, with: Secrets.mark), after: id)
                noteRemoval(of: value, at: range.location, after: id)
            }
        }
        func clean(_ text: String) -> String { text.replacingOccurrences(of: value, with: Secrets.mark) }
        if let title = subject, title.text.contains(value) { subject = FeedbackTitle(text: clean(title.text)) }
        if let name = from, name.contains(value) { from = clean(name) }
        if notes.contains(where: { $0.comment.contains(value) }) {
            notes = notes.map {
                FileNote(id: $0.id, file: $0.file, comment: clean($0.comment), x: $0.x, y: $0.y, startMS: $0.startMS, endMS: $0.endMS)
            }
        }
    }

    // MARK: Photo locations

    func keepsLocation(_ file: Attachment, rule: Choice) -> Bool { keepsLocation?[file.id] ?? (rule == .always) }

    @MainActor private func undecidedLocations(_ rule: Choice) -> [Attachment] {
        rule == .ask ? files.filter { keepsLocation?[$0.id] == nil && PhotoLocation.isIn($0) } : []
    }

    /// The report as it leaves this device. The draft keeps its originals.
    @MainActor func outgoing(_ rule: Choice) async throws -> Report {
        guard frozen == nil else { return self }
        let located = Set(files.filter { PhotoLocation.isIn($0) && !keepsLocation($0, rule: rule) }.map(\.id))
        guard !located.isEmpty else { return self }
        // Photos can be large.
        return try await Task.detached { [self] in try withoutLocation(located) }.value
    }

    private func withoutLocation(_ located: Set<UUID>) throws -> Report {
        var copy = self
        for (index, file) in files.enumerated() where located.contains(file.id) {
            let clean = try PhotoLocation.removed(from: file)
            copy.files[index] = Attachment(info: clean.info, bytes: clean.bytes)
            copy.refer(to: clean.info.id, insteadOf: file.id)
        }
        // None of this is an edit, so it is still the same report.
        copy.subject = subject
        copy.submissionID = submissionID
        copy.exported = exported
        return copy
    }

    // MARK: Questions

    /// Everything that only the person can say before this goes out.
    /// - Parameters:
    ///   - place: Where it goes.
    ///   - following: Whether this adds to a report that is already there.
    ///   - megabytes: The size of an email that may be too large.
    @MainActor func questions(for place: SendPlace, choices: Choices, following: Bool = false, megabytes: Int? = nil) throws -> [SendQuestion] {
        guard frozen == nil else { return [] }
        let trusted = choices.trusts(place.key)
        var questions = [SendQuestion]()
        if place.takesTrust, !trusted, !following { questions.append(.site(place.visibility, to: place.forwards)) }
        if let missing = MissingAttachment.check(message: message, mediaTypes: files.map(\.info.mediaType)) {
            questions.append(.missing(missing))
        }
        questions += secrets.filter { secrecy?.kept.contains($0) != true }.map(SendQuestion.secret)
        let findings = try written().screened().findings, paths = paths
        for file in files {
            guard let path = paths[file.id], findings[path]?.contains(where: { $0 != "email" }) == true else { continue }
            questions.append(.secretFile(file.info.name))
        }
        if place.isOpen, !trusted, findings.values.contains(where: { $0.contains("email") }) { questions.append(.address) }
        let photos = undecidedLocations(choices.rule(.location, for: place.key))
        if !photos.isEmpty { questions.append(.locations(photos.map(\.info.name))) }
        if let megabytes { questions.append(.size(megabytes: megabytes)) }
        return questions
    }

    /// Take the answers into the draft, and remember what the person asked to.
    @MainActor mutating func answer(_ questions: [SendQuestion], with answers: SendAnswers, for place: SendPlace, choices: Choices) {
        for question in questions {
            switch question {
            case .secret(let value):
                if answers.keptSecrets.contains(value) { keepSecret(value) } else { removeSecret(value) }
            case .locations:
                for file in undecidedLocations(choices.rule(.location, for: place.key)) {
                    keepsLocation = (keepsLocation ?? [:]).merging([file.id: answers.includesLocations]) { $1 }
                }
                if answers.remembered.contains(.location) {
                    choices.setRule(answers.includesLocations ? .always : .never, .location, for: place.key, name: place.name)
                }
            case .site:
                if answers.trusts { choices.setTrust(true, for: place.key, name: place.name) }
            default: break
            }
        }
    }
}

/// Who can read what goes to a place. Orange until the person trusts it.
struct VisibilityIcon: View {
    let visibility: Site.Visibility?
    var trusted = false

    var body: some View {
        Group {
            switch visibility {
            case .private: Image(systemName: "lock").accessibilityLabel("Private")
            case .public: Image(systemName: "globe").accessibilityLabel("Public")
            case nil: Image(systemName: "questionmark.circle").accessibilityLabel("Readers not stated")
            }
        }
        .foregroundStyle(visibility == .private || trusted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
    }
}

/// Everything UFB has to ask before sending, in one place.
struct SendCheckSheet: View {
    let place: SendPlace
    let questions: [SendQuestion]
    /// Nil where the report couldn’t go anywhere more private.
    var security: (() -> Void)?
    let send: (SendAnswers) -> Void
    @State private var answers = SendAnswers()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ForEach(questions, id: \.self) { question in
                    Section { SendQuestionRow(question: question, place: place.name, answers: $answers).listRowSeparator(.hidden) }
                }
                if let security { Section { Button("It’s a Security Problem", action: security) } }
            }
            .listSectionSpacing(.compact)
            .navigationTitle(Text(verbatim: place.isEmail ? "Email \(place.name)?" : "Send to \(place.name)?"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back to Draft", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(place.isEmail ? "Next" : "Send") { send(answers) }.mainButton()
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .presentationDetents(questions.count > 2 ? [.large] : [.medium, .large])
    }
}
