import AppKit
import UFB

extension Composer {
    var presetPort: String? { approval?.endpoint.port.map(String.init) ?? launchPort }
    var receiver: URL? { destination ?? (email == nil && unfinished == nil ? LocalReceiver.endpoint(port: port) : nil) }
    var presetName: String { approval == nil ? "Local feedback" : "Codex on this Mac" }
    var receiverName: String {
        if approvesMessage { return "Codex on this Mac" }
        if let presetPort, receiver == LocalReceiver.endpoint(port: presetPort) { return "Local feedback" }
        return "Custom local receiver"
    }

    func configureReceiver(port: String, approval: Approval?) {
        guard LocalReceiver.endpoint(port: port) != nil else { return }
        launchPort = port
        self.approval = approval
        if !hasDraft { self.port = port }
    }

    func useCustomPort(_ value: String) {
        guard destination == nil, !busy, LocalReceiver.endpoint(port: value) != nil else { return }
        email = nil
        unfinished = nil
        port = value
    }

    func usePreset() {
        guard destination == nil, !busy, let presetPort else { return }
        email = nil
        unfinished = nil
        port = presetPort
    }

    /// The text after “To”.
    var destinationText: String {
        if let unfinished { return unfinished }
        if let email { return email }
        guard let receiver else { return "" }
        if approvesMessage || port == presetPort { return receiverName }
        return "127.0.0.1:\(receiver.port ?? 0)"
    }

    /// Use the text as soon as it names a destination. Until then there is none,
    /// so a draft can’t go to the last one while the field says something else.
    func enterDestination(_ text: String) {
        guard destination == nil, !busy, text != destinationText else { return }
        var words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Copied from a mail app: Sam <sam@example.org>
        if let match = words.wholeMatch(of: #/[^<>]*<([^<>]+)>/#) { words = String(match.1) }
        if EmailMessage.address(words) != nil {
            useEmail(words)
        } else if presetPort != nil, words.caseInsensitiveCompare(presetName) == .orderedSame {
            usePreset()
        } else if let match = words.wholeMatch(of: #/(?:http://)?127\.0\.0\.1:(\d+)/?/#),
                  LocalReceiver.endpoint(port: String(match.1)) != nil {
            useCustomPort(String(match.1))
        } else {
            email = nil
            unfinished = text
        }
    }

    /// - Parameter typed: Nil until the person types. A destination that is already there
    ///   is something to change, not something to search for.
    func destinationSuggestions(for typed: String?) -> [DestinationSuggestion] {
        var seen = Set<String>()
        let addresses = recentAddresses().filter { seen.insert($0.lowercased()).inserted }
        var all = addresses.map { DestinationSuggestion(title: $0, icon: "envelope", chosen: $0 == email) }
        if let presetPort {
            all.insert(DestinationSuggestion(title: presetName, icon: "desktopcomputer",
                                             chosen: receiver == LocalReceiver.endpoint(port: presetPort)), at: 0)
        }
        // The list has to fit in the smallest window. Typing finds the rest.
        return Array(DestinationSuggestion.matching(typed ?? "", in: all).prefix(8))
    }

    var destinationHint: String {
        guard let text = unfinished?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return "Enter an email address to send, or save offline."
        }
        if draft.security, !text.contains("@"), text.contains(".") {
            return securityRoute == nil ? "Press Return to look for this site’s private contact."
                : "To send from this app, enter an email address you trust."
        }
        if !text.contains("@"), text.contains(".") {
            return "This app can’t look up websites yet. Enter an email address instead."
        }
        if text.contains(","), text.contains("@") { return "Send to one email address at a time." }
        return "Finish the email address to send, or save offline."
    }
}

struct FoundSecurity: Equatable {
    let place: String
    let route: SecurityRoute
}

extension Composer {
    /// Marking a draft only changes what it says and where it can go. It never sends anything.
    func markSecurity(_ on: Bool) {
        guard !busy, report == nil, draft.security != on else { return }
        // An address found for this report isn’t the usual one.
        if !on, let foundSecurity, foundSecurity.route.email != nil, foundSecurity.route.email == email {
            email = nil
            unfinished = foundSecurity.place
        }
        foundSecurity = nil
        draft.security = on
    }

    var securityRoute: SecurityRoute? {
        guard draft.security else { return nil }
        if let foundSecurity, unfinished == foundSecurity.place || foundSecurity.route.email != nil && foundSecurity.route.email == email {
            return foundSecurity.route
        }
        if let email { return .chosen(email) }
        return receiver == nil ? nil : .chosen(receiverName == "Custom local receiver" ? "a receiver on this Mac" : receiverName)
    }

    var canFindSecurity: Bool {
        guard draft.security, !searchingSecurity, let text = unfinished else { return false }
        return !text.contains("@") && text.contains(".")
    }

    /// Ask the site in “To” for its private contact. An email address replaces the site there.
    func findSecurity(using connection: Connection = .direct) async {
        guard canFindSecurity, !busy, let place = unfinished else { return }
        searchingSecurity = true
        defer { searchingSecurity = false }
        let draftID = localID
        var route: SecurityRoute
        do { route = try await SecurityRoute.find(place, using: connection) }
        catch { route = .none }
        // This app sends to websites only by email.
        if route == .usual { route = .none }
        guard localID == draftID, draft.security, unfinished == place else { return }
        if let address = route.email { useEmail(address) }
        foundSecurity = FoundSecurity(place: place, route: route)
    }

    func copyMessage() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(MessageDocument.words(draft.message), forType: .string)
    }
}

// Bind Send Anyway to the reviewed report and receiver. A stale alert must
// not authorize a different submission or silently redirect a retry.
struct LocalSendChecks: Equatable {
    let id: UUID
    let endpoint: URL
    let missing: MissingAttachment?
    let screenshotID: UUID?
    // Set when the message mentions a screenshot and the suggested one is still undecided.
    var offersScreenshot: Bool { screenshotID != nil }
    let message: String

    init?(reviewed: ReviewedDraft, endpoint: URL, name: String, screenshotID: UUID?, checkEvidence: Bool) {
        let draft = reviewed.draft
        let attachments = SendChecks(message: draft.message, mediaTypes: draft.files.map(\.info.mediaType))
        var warnings = [String]()
        if let attachments { warnings.append(attachments.message) }
        let offered = [.screenshot, .both].contains(attachments?.missing) ? screenshotID : nil
        if offered != nil {
            warnings.append("You can add the suggested screenshot and check it for private details, or send without it.")
        }
        if checkEvidence {
            let screening = reviewed.report.screened()
            if !draft.files.isEmpty {
                warnings.append("This receiver will get all attached files, including their names and metadata.")
            }
            if draft.app != nil { warnings.append("The selected app details will also be shared.") }
            if !screening.findings.isEmpty {
                warnings.append("The report may contain a private address or credential.")
            }
            if !screening.unchecked.isEmpty {
                warnings.append("Some file contents couldn’t be checked on this Mac.")
            }
        }
        guard !warnings.isEmpty else { return nil }
        id = draft.id
        self.endpoint = endpoint
        missing = attachments?.missing
        self.screenshotID = offered
        message = (["Send to \(name) at \(endpoint.absoluteString)?"] + warnings).joined(separator: "\n\n")
    }
}
