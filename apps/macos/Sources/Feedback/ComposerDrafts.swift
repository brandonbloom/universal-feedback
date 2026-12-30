import Foundation
@_spi(Apps) import UFB
@_spi(Apps) import UFBUI

// Keep file I/O off the main actor. An explicit save, switch or delete must
// finish after any autosave already writing the same draft.
actor DraftLibrary {
    private let store: DraftStore
    init(_ store: DraftStore) { self.store = store }

    func entries() throws -> [DraftEntry] { try store.entries() }
    func selected() throws -> (id: UUID, since: Date)? { try store.selection() }

    func write(_ draft: Draft?, id: UUID, port: String, email: String?, externalURL: URL?, retry: Bool) throws -> [DraftEntry] {
        try Task.checkCancellation()
        if let draft {
            try store.save(draft, id: id, port: port, email: email, externalURL: externalURL, retry: retry)
            try store.select(id)
        } else {
            try store.delete(id)
            try store.select(nil)
        }
        return try store.entries()
    }

    func open(_ id: UUID, selecting: Bool) throws -> (draft: Draft, port: String, email: String?, externalURL: URL?, retry: Bool) {
        let result = try store.load(id)
        if selecting { try store.select(id) }
        return result
    }

    func deselect() throws { try store.select(nil) }

    func delete(_ id: UUID, active: Bool) throws {
        if active { try store.select(nil) }
        try store.delete(id)
    }
}

extension Composer {
    // Tests and previews have no storage unless they install a disposable store.
    func restoreDrafts(from store: DraftStore) async {
        guard library == nil else { return }
        let storage = DraftLibrary(store)
        library = storage
        busy = true
        defer { busy = false }
        do {
            draftEntries = try await storage.entries()
            guard let (id, since) = try await storage.selected() else { return }
            if draftEntries.contains(where: { $0.id == id && $0.retry }) || Self.isActive(since: since) {
                // Restarting the app is not a change to the draft.
                try await loadDraft(id, from: storage, selecting: false)
                activity = since
            } else { try await storage.deselect() }
        } catch { draftError = "Could not restore local drafts. Check the drafts folder." }
    }

    func draftChanged() {
        guard library != nil, !replacingDraft else { return }
        activity = Date()
        if hasDraft { setAside = nil }
        revision += 1
        needsSave = true
        autosave?.cancel()
        autosave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            _ = await self?.persistDraft()
        }
    }

    @discardableResult
    func flushDraft() async -> Bool {
        autosave?.cancel()
        autosave = nil
        return await persistDraft()
    }

    private func persistDraft() async -> Bool {
        guard let library, needsSave else { return true }
        let version = revision
        // A retry sends the same report again, so keep that instead of what the rules would make of the draft now.
        var draft = destination == nil ? self.draft : report?.draft ?? self.draft
        if destination == nil { draft.offeredApp = dismissedApp || rule(.app) == .never ? nil : suggestion }
        do {
            let entries = try await library.write(hasDraft ? draft : nil, id: localID, port: destination?.port.map(String.init) ?? port,
                                                  // Leave out unfinished text. It can hold anything, such as a pasted password.
                                                  // Older versions see an empty address, so they never fall back to the local receiver.
                                                  email: unfinished == nil && external == nil && trackerURL == nil ? email : "",
                                                  externalURL: external?.url ?? trackerURL,
                                                  retry: destination != nil)
            guard !Task.isCancelled, version == revision else { return false }
            draftEntries = entries
            draftError = nil
            needsSave = false
            return true
        } catch {
            if !Task.isCancelled, version == revision {
                draftError = "Could not save this draft. It remains in memory. Check local storage and try again."
            }
            return false
        }
    }

    /// Saved with the draft, so it goes to the same place later.
    private var trackerURL: URL? { receiver.flatMap { LocalReceiver.isLocal($0) ? nil : $0 } }

    func refreshDrafts() async {
        guard let library else { return }
        do { draftEntries = try await library.entries() }
        catch { draftError = "Could not read local drafts." }
    }

    private func loadDraft(_ id: UUID, from library: DraftLibrary, selecting: Bool = true) async throws {
        let saved = try await library.open(id, selecting: selecting)
        let snapshot = saved.retry ? try saved.draft.review() : nil
        reset()
        replacingDraft = true
        defer { replacingDraft = false }
        localID = id
        activity = Date()
        draft = saved.draft
        port = saved.port
        usesTracker = tracker != nil && saved.externalURL == tracker?.resource
        if let url = saved.externalURL {
            if !usesTracker {
                external = restoredDestination(url)
                if external == nil { unfinished = "" }
            }
        } else if let address = saved.email {
            if address.isEmpty { unfinished = "" } else { email = address }
        }
        suggestion = saved.draft.app ?? saved.draft.offeredApp
        if let snapshot {
            report = snapshot
            destination = saved.externalURL ?? LocalReceiver.endpoint(port: port)
            status = "Delivery unconfirmed."
        }
    }

    @discardableResult
    func openDraft(_ id: UUID) async -> Bool {
        guard !busy, !capture.active, let library else { return false }
        if id == localID { return true }
        busy = true
        defer { busy = false }
        guard await flushDraft() else { return false }
        do {
            try await loadDraft(id, from: library)
            return true
        } catch {
            draftError = "Could not open that draft. Your current draft is unchanged."
            return false
        }
    }

    /// - Parameter keepingActive: The current draft stays the active one until this one has something in it.
    @discardableResult
    func newDraft(suggestCapture: Bool = true, keepingActive: Bool = false) async -> Bool {
        guard !busy, !capture.active else { return false }
        busy = true
        defer { busy = false }
        guard await flushDraft() else { return false }
        let previous = library != nil && hasDraft ? localID : setAside
        do {
            if !keepingActive { try await library?.deselect() }
            reset()
            if keepingActive { setAside = previous }
            busy = false
            if suggestCapture { didStartDraft?() }
            return true
        } catch {
            draftError = "Could not start a new draft."
            return false
        }
    }

    func startShortcutDraft(_ message: String) async -> Bool {
        guard library != nil, draftError == nil, sendChecks == nil,
              !capture.preparing, capture.automatic == nil,
              await newDraft(suggestCapture: false) else { return false }
        port = presetPort ?? ""
        draft.message = message
        return true
    }

    /// An empty form is not a draft. Closing it untouched brings back the draft it replaced.
    func returnToActiveDraft() async {
        guard !hasDraft, let id = setAside else { return }
        setAside = nil
        guard draftEntries.contains(where: { $0.id == id }) else { return }
        let since = activity
        if await openDraft(id) { activity = since }
    }

    /// Unsent feedback stops being the active draft after a day without a change.
    static func isActive(since: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(since) < 24 * 60 * 60 }

    /// Keep an old draft, but stop bringing it up. Unconfirmed deliveries still need Retry.
    func retireDraft(now: Date = Date()) async {
        guard hasDraft, report == nil, library != nil, !Self.isActive(since: activity, now: now) else { return }
        await newDraft(suggestCapture: false)
    }

    /// A few words to recognize the draft by.
    var snippet: String {
        let text = [draft.title?.value, MessageDocument.words(draft.message)].compactMap { $0 }
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.first { !$0.isEmpty }
        guard let text else {
            return draft.files.isEmpty ? "No message yet" : draft.files.count == 1 ? "1 file" : "\(draft.files.count) files"
        }
        return text.count > 44 ? String(text.prefix(43)) + "…" : text
    }

    /// Continue what the person was adding to a sent report, or start. Its draft is stored under that report.
    /// - Parameter focusing: Whether the text takes the keyboard.
    func openAnswer(to question: Question, in store: DraftStore, focusing: Bool = true) async -> Bool {
        await restoreDrafts(from: store)
        guard follows(question.address) else { return false }
        let issue = GitHubIssues.repository(of: question.address).flatMap { DestinationPlugin.github.matches($0).first }
        if draftEntries.contains(where: { $0.id == question.report }) {
            guard await openDraft(question.report) else { return false }
        } else if localID != question.report {
            guard await newDraft(suggestCapture: false) else { return false }
            localID = question.report
        }
        replacingDraft = true
        defer { replacingDraft = false }
        external = issue
        usesTracker = issue == nil && !LocalReceiver.isLocal(question.address)
        if issue == nil, !usesTracker, let port = question.address.port { self.port = String(port) }
        if !focusing { cursor.focus = nil }
        self.question = question
        return true
    }

    @discardableResult
    func deleteDraft(_ id: UUID) async -> Bool {
        guard !busy, !capture.active, let library else { return false }
        busy = true
        defer { busy = false }
        let active = id == localID
        if active { autosave?.cancel() }
        do {
            try await library.delete(id, active: active)
            if active { reset() }
            draftEntries.removeAll { $0.id == id }
            return true
        } catch {
            draftError = "Could not delete the saved draft."
            return false
        }
    }
}
