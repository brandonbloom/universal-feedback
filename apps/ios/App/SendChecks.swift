import SwiftUI
import UFB
@_spi(Apps) import UFBUI

/// Where a draft is about to go.
struct SendPlace: Equatable {
    let name: String
    /// What this device remembers the place by.
    let key: String
    let visibility: Site.Visibility?
    /// Another host that the site sends feedback to.
    var forwards: String?
    /// Set where another app or page takes over.
    var handover: Handover?

    init(email: String) {
        self.init(name: email, key: KnownDestination.id(email: email), handover: .email)
    }

    init?(_ match: DestinationMatch) {
        guard let handover = match.handover else { return nil }
        if handover == .email { self.init(email: match.name); return }
        self.init(name: match.name, key: match.url.absoluteString, handover: handover)
    }

    private init(name: String, key: String, handover: Handover) {
        self.name = name
        self.key = key
        visibility = nil
        self.handover = handover
    }

    init(name: String, origin: URL, site: Site) {
        self.name = name
        // A tracker that this device knows has said who can read it, whether or not it answers now.
        let tracker = Trackers.find(origin), send = tracker == nil ? site.send?.url : nil
        visibility = tracker == nil ? site.visibility : site.visibility ?? tracker?.visibility
        key = KnownDestination.id(site: tracker?.origin ?? origin, send: send, visibility: visibility)
        if let host = send?.host(), host.lowercased() != origin.host()?.lowercased() { forwards = host }
    }

    /// The site shares reports with people the person didn’t pick, or doesn’t say.
    var isOpen: Bool { handover?.isOpen ?? (visibility != .private) }
    /// Whether the person can say that the place is fine. Another app or page shows that itself.
    var takesTrust: Bool { handover == nil && (isOpen || forwards != nil) }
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
        guard isSite, let url = URL(string: id) else { return nil }
        let host = URLComponents(string: id)?.queryItems?.first { $0.name == "to" }?.value
        var site = Site()
        site.visibility = visibility
        site.send = host.flatMap { URL(string: "https://" + $0) }.map { Site.Destination(url: $0) }
        return SendPlace(name: name, origin: url, site: site)
    }

    /// The same place, for To. A bare domain there means HTTPS.
    var destination: String { icon == .email ? name : !isSite ? id : String(id.prefix { $0 != "?" && $0 != "#" }) }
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
            } else if let origin = try? report.origin(), let tracker = report.tracker {
                let place = SendPlace(name: tracker.title, origin: origin, site: Site())
                record(place.key, name: place.name, at: report.modified)
            }
        }
    }
}

extension Report {
    // MARK: Photo locations

    @MainActor private func undecidedLocations(_ rule: Choice) -> [Attachment] {
        rule == .ask ? files.filter { keepsLocation?[$0.id] == nil && PhotoLocation.isIn($0) } : []
    }

    /// The report as it leaves this device. The draft keeps its originals.
    @MainActor func outgoing(_ rule: Choice) async throws -> Report {
        guard frozen == nil else { return self }
        let located = located(rule)
        guard !located.isEmpty else { return self }
        // Photos can be large.
        return try await Task.detached { [self] in try withoutLocation(located) }.value
    }

    private func withoutLocation(_ located: Set<UUID>) throws -> Report {
        var copy = self
        try copy.removeLocations(from: located)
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
        let findings = try written().screened().findings
        questions += contentQuestions(findings)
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

    var body: some View {
        SendQuestionSheet(place.handover?.question(place.name) ?? "Send to \(place.name)?", place: place.name,
                          action: place.handover != nil ? "Next" : "Send", questions: questions, remembers: true, send: send) {
            if let security { Section { Button("It’s a Security Problem", action: security) } }
        }
    }
}
