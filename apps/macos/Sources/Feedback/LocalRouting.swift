import AppKit
import UFB

extension Composer {
    var presetPort: String? { approval?.endpoint.port.map(String.init) ?? launchPort }
    var receiver: URL? { destination ?? (email == nil && external == nil && unfinished == nil ? LocalReceiver.endpoint(port: port) : nil) }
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
        external = nil
        unfinished = nil
        port = value
    }

    func usePreset() {
        guard destination == nil, !busy, let presetPort else { return }
        email = nil
        external = nil
        unfinished = nil
        port = presetPort
    }

    /// The text after “To”.
    var destinationText: String {
        if let unfinished { return unfinished }
        if let email { return email }
        if let external { return external.name }
        guard let receiver else { return "" }
        if approvesMessage || port == presetPort { return receiverName }
        return "127.0.0.1:\(receiver.port ?? 0)"
    }

    private func matches(_ text: String) -> [DestinationMatch] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Copied from a mail app: Sam <sam@example.org>
        if let match = words.wholeMatch(of: #/[^<>]*<([^<>]+)>/#) {
            return DestinationPlugin.email.matches(String(match.1))
        }
        return DestinationPlugin.matches(words, in: plugins)
    }

    var pendingMatches: [DestinationMatch] { unfinished.map(matches) ?? [] }

    var matchedPlugin: DestinationPlugin? {
        if receiver != nil { return .localReceiver }
        if email != nil { return .email }
        let choices = external.map { [$0] } ?? pendingMatches
        guard choices.count == 1, let match = choices.first else { return nil }
        return plugins.first { $0.id == match.pluginID }
    }

    /// Invalidate the old recipient immediately. Keep a pasted or partially typed URL intact
    /// until the person finishes editing, even when its prefix already names a repository.
    func enterDestination(_ text: String) {
        guard destination == nil, !busy, text != destinationText else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if presetPort != nil, words.caseInsensitiveCompare(presetName) == .orderedSame {
            usePreset()
            return
        }
        let choices = matches(words)
        if choices.count == 1, let match = choices.first {
            if match.pluginID == DestinationPlugin.email.id { return useEmail(match.name) }
            if match.pluginID == DestinationPlugin.localReceiver.id, let port = match.url.port {
                return useCustomPort(String(port))
            }
        }
        email = nil
        external = nil
        unfinished = text
    }

    func finishDestination() {
        guard !busy, destination == nil else { return }
        let choices = pendingMatches
        guard choices.count == 1, let match = choices.first,
              match.pluginID != DestinationPlugin.website.id else { return }
        external = match
        unfinished = nil
    }

    private func suggestion(_ match: DestinationMatch) -> DestinationSuggestion {
        let plugin = plugins.first { $0.id == match.pluginID }
        return DestinationSuggestion(title: "\(plugin?.name ?? match.pluginID) · \(match.name)",
                                     icon: plugin?.icon ?? .other, chosen: external?.url == match.url,
                                     address: match.url.absoluteString)
    }

    /// - Parameter typed: Nil until the person types. A destination that is already there
    ///   is something to change, not something to search for.
    func destinationSuggestions(for typed: String?) -> [DestinationSuggestion] {
        let choices = pendingMatches
        if choices.count > 1 { return choices.map(suggestion) }
        var seen = Set<String>()
        let addresses = recentAddresses().filter { seen.insert($0.lowercased()).inserted }
        var all = addresses.map { DestinationSuggestion(title: $0, icon: .email, chosen: $0 == email) }
        for entry in draftEntries {
            guard let url = entry.externalURL, seen.insert(url.absoluteString).inserted,
                  let match = restoredDestination(url) else { continue }
            all.append(suggestion(match))
        }
        if let presetPort {
            all.insert(DestinationSuggestion(title: presetName, icon: .local,
                                             chosen: receiver == LocalReceiver.endpoint(port: presetPort)), at: 0)
        }
        // The list has to fit in the smallest window. Typing finds the rest.
        return Array(DestinationSuggestion.matching(typed ?? "", in: all).prefix(8))
    }

    func restoredDestination(_ url: URL) -> DestinationMatch? {
        let choices = matches(url.absoluteString)
        guard choices.count == 1, let match = choices.first, match.url == url,
              match.url.scheme?.hasPrefix("ufb+") == true else { return nil }
        return match
    }

    /// A destination this app recognizes but can’t send to. Saving a bundle is what’s left.
    func unsendable(editing: Bool) -> DestinationMatch? {
        guard destinationError(editing: editing) != nil else { return nil }
        let choices = pendingMatches
        return choices.count > 1 ? nil : external ?? choices.first
    }

    /// A recognized but unsupported address fails immediately. Wait for Return or blur
    /// before treating an incomplete address as an error.
    func destinationError(editing: Bool) -> String? {
        guard receiver == nil, email == nil, !destinationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !canFindSecurity, !searchingSecurity, securityRoute == nil else { return nil }
        let choices = pendingMatches
        if editing && external == nil && choices.count != 1 { return nil }
        if choices.count > 1 { return "Choose a destination from the list." }
        if let match = external ?? choices.first {
            if match.pluginID == DestinationPlugin.website.id {
                return "This app can’t look up websites yet. Save a bundle or enter an email address."
            }
            let name = plugins.first { $0.id == match.pluginID }?.name ?? match.pluginID
            return "This app can’t send to \(name) yet. Save a bundle or choose another destination."
        }
        if let text = unfinished, text.contains(","), text.contains("@") {
            return "Send to one email address at a time."
        }
        return "Unrecognized destination. Check the address or save a copy."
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
        if let foundSecurity, securityPlace == foundSecurity.place || foundSecurity.route.email != nil && foundSecurity.route.email == email {
            return foundSecurity.route
        }
        if let email { return .chosen(email) }
        return receiver == nil ? nil : .chosen(receiverName == "Custom local receiver" ? "a receiver on this Mac" : receiverName)
    }

    private var securityPlace: String? {
        let choices = pendingMatches
        guard choices.count <= 1 else { return nil }
        if let match = external ?? choices.first, match.pluginID == DestinationPlugin.github.id {
            return "https://github.com/" + match.name
        }
        guard let text = unfinished, !text.contains("@"), text.contains(".") else { return nil }
        return text
    }

    var canFindSecurity: Bool { draft.security && !searchingSecurity && securityPlace != nil }

    /// Ask the site in “To” for its private contact. An email address replaces the site there.
    func findSecurity(using connection: Connection = .direct) async {
        guard canFindSecurity, !busy, let place = securityPlace else { return }
        searchingSecurity = true
        defer { searchingSecurity = false }
        let draftID = localID
        var route: SecurityRoute
        do { route = try await SecurityRoute.find(place, using: connection) }
        catch { route = .none }
        // This app sends to websites only by email.
        if route == .usual { route = .none }
        guard localID == draftID, draft.security, securityPlace == place else { return }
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
