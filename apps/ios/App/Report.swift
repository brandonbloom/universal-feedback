import Foundation
import os
import UFB

enum Issue: String, LocalizedError {
    case file = "Choose up to 16 nonempty files totaling at most 16 MiB, with names up to 128 characters."
    case endpoint = "Enter a web address such as example.org. Leave out credentials, paths and queries."
    case content = "Include a file or a message. Messages can contain up to 16,384 Unicode scalars."
    case sender = "This delivery started from another account. Sign in with that one, or choose Edit as New Draft."
    case keychain = "Couldn’t keep this sign-in on your device. Try again."
    case account = "Sign in with the Fulbloom account that started this delivery, or choose Edit as New Draft."
    case signedOut = "Sign in to Fulbloom again to send."
    case unconfirmed = "Couldn’t confirm this device with Fulbloom. Try again."
    case moved = "This site now sends feedback somewhere else. Choose Edit as New Draft to send it there."
    case incomplete = "The receiver has not confirmed all files. Retry to check again."
    var errorDescription: String? { rawValue }
}

struct Attachment: Codable, DraftFile {
    let info: FileInfo
    let bytes: Data
    var id: UUID { info.id }
}

struct ReportingApp: Codable {
    let name: String
    let version: String
    var via: String { "\(name) \(version)" }

    static var current: Self? {
        let bundle = Bundle.main
        guard let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return nil }
        return Self(name: name, version: version)
    }
}

/// What a send started with. Its content no longer changes, so a retry sends the same report.
struct SentCopy: Codable, Equatable {
    let id: UUID
    let message, subject: String?
}

/// The account that a delivery went out with. Local only. Never add it to the report or exported bundle.
struct SentAs: Codable, Equatable {
    let signIn: UUID
    let name: String
}

/// The receiver’s answer. Older ones have only a time.
struct Receipt: Codable {
    var received: String?
    var ref: String?
    /// Private, because an address like this may work for anyone.
    var report: URL?
}

/// A draft, and what became of it. The report that leaves this device is a `UFB.Report`.
struct Report: Codable, Identifiable, MessageDraft {
    var id = UUID()
    // Keep the library key stable when editing a previously exported draft.
    var submissionID: UUID?
    var exported: Bool?
    // Keep the original producer when drafts survive app updates.
    private(set) var producer: ReportingApp? = .current
    var subject: FeedbackTitle? { didSet { edited() } }
    var message = "" {
        didSet {
            guard message != oldValue else { return }
            if subject?.generated == true, MessageDocument.words(message) != MessageDocument.words(oldValue) {
                subject = nil
            }
            edited()
        }
    }
    var destination = ""
    var files: [Attachment] = [] { didSet { edited() } }
    // Drafts from older versions of the app have none.
    private(set) var comments: [FileNote]?
    var notes: [FileNote] {
        get { comments ?? [] }
        set { comments = newValue; edited() }
    }
    // Drafts from older versions of the app have none.
    private(set) var securityProblem: Bool?
    /// The person says that this is about a security problem.
    var security: Bool {
        get { securityProblem ?? false }
        set { securityProblem = newValue; edited() }
    }
    /// What the person calls themselves, or “anonymous”. Mostly nil.
    var from: String? { didSet { if from != oldValue { edited() } } }
    /// Whether the person left their account off. A draft without an account doesn’t know either way.
    var withholdsAccount: Bool?
    /// Whether an email carries the signature, if this draft differs from the settings. The report never says.
    var signed: Bool?
    private(set) var sentAs: SentAs?
    /// The receiver refused whoever sent this, so the next try may come from someone else.
    private(set) var senderRefused: Bool?
    // A local retry binding only. Never add it to the report or exported bundle.
    var householdReporter: String?
    private(set) var frozenOrigin: URL?
    // Where the site asked for this report to go.
    private(set) var frozenAddress: URL?
    var frozen: SentCopy?
    var receipt: Receipt?
    var delivered = false
    var modified = Date()

    static func newDraft(useHousehold: Bool) -> Report {
        Report(destination: useHousehold ? Household.origin.absoluteString : "")
    }

    var title: String {
        if let value = frozen?.subject ?? subject?.value { return value }
        let text = MessageDocument.words(message).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? files.first?.info.name ?? "No subject" : text
    }

    var sendChecks: SendChecks? {
        guard frozen == nil else { return nil }
        return SendChecks(message: message, mediaTypes: files.map { $0.info.mediaType })
    }

    /// What to confirm before sending to a site.
    func sendWarning(for site: Site) throws -> String? {
        let url = try origin()
        guard frozen == nil else { return nil }
        var warnings = [String]()
        if let missing = sendChecks { warnings.append(missing.message) }
        if !Household.matches(url) {
            let screening = try written().screened()
            if let host = site.send?.url.host, host != url.host {
                warnings.append("This site’s feedback goes to \(host).")
            }
            switch site.visibility {
            case .public: warnings.append("The site says anyone can read what you send.")
            case .private: break
            case nil: warnings.append("The site doesn’t say who can read what you send.")
            }
            if !files.isEmpty {
                warnings.append("This destination will receive \(files.count == 1 ? "the attached file" : "all \(files.count) attached files"), including filenames and metadata.")
            }
            if !screening.findings.isEmpty {
                warnings.append("Your report may contain a private address or credential. Check it before sharing.")
            }
            if !screening.unchecked.isEmpty {
                warnings.append("Some file contents couldn’t be checked on this device.")
            }
        }
        guard !warnings.isEmpty else { return nil }
        let place = [site.name, url.absoluteString].compactMap { $0 }.joined(separator: " at ")
        return (["Send to \(place)?"] + warnings).joined(separator: "\n\n")
    }

    var remaining: Int { (16 << 20) - files.reduce(0) { $0 + $1.bytes.count } }

    mutating func attach(_ bytes: Data, name: String, type: String) throws {
        guard frozen == nil, files.count < 16, !bytes.isEmpty, bytes.count <= remaining,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.unicodeScalars.count <= 128 else { throw Issue.file }
        files.append(Attachment(info: FileInfo(name: name, mediaType: type, data: bytes), bytes: bytes))
    }

    mutating func remove(_ file: Attachment) {
        forget(file.id)
        files.removeAll { $0.id == file.id }
    }

    /// A local match only. No repository access or issue delivery is implied.
    var repository: DestinationMatch? {
        guard frozen == nil else { return nil }
        return DestinationPlugin.github.matches(destination).first
    }

    /// The destination recognized by the composer, independent of delivery availability.
    var destinationIcon: DestinationIcon? {
        if repository != nil { return .github }
        if email != nil { return .email }
        guard let site = try? origin() else { return nil }
        if Household.matches(site) { return .household }
        return site.scheme == "http" ? .local : .website
    }

    /// The reason this completed address cannot receive an ordinary report.
    func destinationError(editing: Bool) -> String? {
        guard !editing, !security, !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        switch destinationIcon {
        case nil: return "Enter an email address, website or repository."
        default: return nil
        }
    }

    /// The text after “To”.
    var destinationText: String {
        get {
            if destination.hasPrefix("ufb+github://"), let repository { return repository.name }
            return Household.matches(try? origin()) ? Household.name : destination
        }
        set {
            guard newValue != destinationText else { return }
            let words = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            destination = words.caseInsensitiveCompare(Household.name) == .orderedSame
                ? Household.origin.absoluteString : newValue
        }
    }

    /// The destination as people say it, without the start of a web address.
    var destinationName: String {
        let text = destinationText.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = ["https://", "http://"].first { text.lowercased().hasPrefix($0) } ?? ""
        let name = text.dropFirst(start.count)
        return String(name.hasSuffix("/") ? name.dropLast() : name)
    }

    /// The site to look up. A bare domain means HTTPS.
    func origin() throws -> URL {
        let text = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: text.contains("://") ? text : "https://" + text),
              let host = parts.host, !host.isEmpty,
              parts.scheme == "https" && host.contains(".") ||
                  parts.scheme == "http" && ["127.0.0.1", "localhost"].contains(host),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              ["", "/"].contains(parts.path), (1...65535).contains(parts.port ?? 443),
              let url = parts.url, frozenOrigin == nil || frozenOrigin == url else { throw Issue.endpoint }
        return url
    }

    private mutating func edited() {
        if exported == true && frozen == nil {
            submissionID = UUID()
            exported = false
        }
    }

    mutating func archive() throws -> Data {
        let bytes = try written().archive()
        exported = true
        return bytes
    }

    /// The report as it leaves this device.
    func written() throws -> UFB.Report {
        guard message.unicodeScalars.count <= 16384 else { throw Issue.content }
        var fields = [String: String]()
        fields["subject"] = frozen == nil ? subject?.value : frozen?.subject
        fields["from"] = from
        fields["via"] = producer?.via
        if security { fields["security"] = "yes" }
        do { return try written(id: frozen?.id ?? submissionID ?? id, fields: fields) }
        catch is InvalidReport { throw Issue.content }
    }

    func sentCopy() throws -> SentCopy {
        let report = try written()
        return SentCopy(id: report.id, message: message, subject: report.fields["subject"])
    }

    /// Send to the site from ``origin()``. Sending again after a failure is safe.
    @MainActor func send(to site: Site, using connection: Connection, reporter: String? = nil,
                         as sender: SentAs? = nil, checkpoint: (Report) throws -> Void) async throws {
        let url = try origin()
        guard let destination = site.send else { throw Issue.endpoint }
        guard frozenAddress == nil || Household.sameInbox(frozenAddress, destination.url) else { throw Issue.moved }
        var copy = self
        if Household.matches(url) {
            guard let reporter, Household.validReporter(reporter),
                  frozen == nil || householdReporter == reporter else { throw Issue.account }
            copy.householdReporter = reporter
        } else if householdReporter != nil || reporter != nil {
            throw Issue.endpoint
        }
        // IDs are separate for each sender, so another account could store the report twice.
        guard frozen == nil || senderRefused == true || sentAs?.signIn == sender?.signIn else { throw Issue.sender }
        copy.sentAs = sender
        copy.senderRefused = nil
        let report = try written()
        copy.frozenOrigin = url
        copy.frozenAddress = destination.url
        copy.frozen = try sentCopy()
        try checkpoint(copy)
        let stored = OSAllocatedUnfairLock(initialState: false)
        let delivery: Delivery
        do { delivery = try await connection.send(report, to: destination) { _ in stored.withLock { $0 = true } } }
        catch let refusal as RefusedReport where [401, 403].contains(refusal.status) && !Household.matches(url) {
            guard !stored.withLock({ $0 }) else { throw refusal }
            // Nothing arrived, so a first try goes back to being a draft.
            if frozen == nil { copy = self } else { copy.senderRefused = true }
            try checkpoint(copy)
            throw refusal
        }
        guard delivery.missing.isEmpty else { throw Issue.incomplete }
        copy.receipt = Receipt(ref: delivery.ref, report: delivery.report)
        copy.delivered = true
        try checkpoint(copy)
    }
}

extension Report {
    /// Add this to a sent report, at the address its receiver gave. Sending again after a failure is safe.
    @MainActor func reply(to address: URL, using connection: Connection, checkpoint: (Report) throws -> Void) async throws {
        var copy = self
        copy.frozen = try sentCopy()
        try checkpoint(copy)
        let stored = OSAllocatedUnfairLock(initialState: false)
        let delivery: Delivery
        do {
            delivery = try await connection.send(written(), to: Site.Destination(url: address, later: true)) { _ in
                stored.withLock { $0 = true }
            }
        } catch let refusal as RefusedReport where (400..<500).contains(refusal.status) && frozen == nil {
            // Nothing arrived, so it goes back to being a draft.
            if !stored.withLock({ $0 }) { try checkpoint(self) }
            throw refusal
        }
        guard delivery.missing.isEmpty else { throw Issue.incomplete }
        copy.delivered = true
        try checkpoint(copy)
    }

    /// Nothing to keep: no words, files or subject. A suggested subject doesn’t count.
    var isBlank: Bool {
        files.isEmpty && message.allSatisfy(\.isWhitespace) &&
            (subject?.generated == true || subject?.text.allSatisfy(\.isWhitespace) != false)
    }
}

// Compare only editable fields. Attachment bytes are immutable for a given ID.
struct DraftSnapshot: Equatable {
    private let message: String
    private let subject: String?
    private let generated: Bool
    private let destination: String
    private let files: [UUID]
    private let notes: [FileNote]
    private let security: Bool
    private let from: String?
    private let withholdsAccount: Bool
    private let signed: Bool?

    init(_ report: Report) {
        message = report.message
        subject = report.subject?.text
        generated = report.subject?.generated == true
        destination = report.destination
        files = report.files.map(\.id)
        notes = report.notes
        security = report.security
        from = report.from
        withholdsAccount = report.withholdsAccount == true
        signed = report.signed
    }

    func risksLosingEdits(in report: Report) -> Bool {
        guard report.frozen == nil else { return false }
        if message != report.message || destination != report.destination || files != report.files.map(\.id) ||
            notes != report.notes || security != report.security || from != report.from ||
            withholdsAccount != (report.withholdsAccount == true) || signed != report.signed {
            return true
        }
        // An automatic suggestion on reopening a saved draft is not a user edit.
        if subject == nil && report.subject?.generated == true { return false }
        return (subject ?? "") != (report.subject?.text ?? "") || generated != (report.subject?.generated ?? false)
    }
}
