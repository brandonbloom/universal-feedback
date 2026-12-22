import Foundation

// Keep file I/O off the main actor. An explicit save, switch or delete must
// finish after any autosave already writing the same draft.
actor DraftLibrary {
    private let store: DraftStore
    init(_ store: DraftStore) { self.store = store }

    func entries() throws -> [DraftEntry] { try store.entries() }
    func selected() throws -> UUID? { try store.selected() }

    func write(_ draft: Draft?, id: UUID, port: String, email: String?, retry: Bool) throws -> [DraftEntry] {
        try Task.checkCancellation()
        if let draft {
            try store.save(draft, id: id, port: port, email: email, retry: retry)
            try store.select(id)
        } else {
            try store.delete(id)
            try store.select(nil)
        }
        return try store.entries()
    }

    func open(_ id: UUID) throws -> (draft: Draft, port: String, email: String?, retry: Bool) {
        let result = try store.load(id)
        try store.select(id)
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
            if let id = try await storage.selected() { try await loadDraft(id, from: storage) }
        } catch { draftError = "Could not restore local drafts. Check the drafts folder." }
    }

    func draftChanged() {
        guard library != nil, !replacingDraft else { return }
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
        do {
            let entries = try await library.write(hasDraft ? draft : nil, id: localID, port: destination?.port.map(String.init) ?? port,
                                                  // Leave out unfinished text. It can hold anything, such as a pasted password.
                                                  email: unfinished == nil ? email : "",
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

    func refreshDrafts() async {
        guard let library else { return }
        do { draftEntries = try await library.entries() }
        catch { draftError = "Could not read local drafts." }
    }

    func saveDraft(dismiss: () -> Void) async {
        guard !busy, !capture.active, hasDraft, library != nil else { return }
        busy = true
        defer { busy = false }
        if await flushDraft() { dismiss() }
    }

    private func loadDraft(_ id: UUID, from library: DraftLibrary) async throws {
        let saved = try await library.open(id)
        let snapshot = saved.retry ? try saved.draft.review() : nil
        reset()
        replacingDraft = true
        defer { replacingDraft = false }
        localID = id
        draft = saved.draft
        port = saved.port
        if let address = saved.email {
            if address.isEmpty { unfinished = "" } else { email = address }
        }
        suggestion = saved.draft.app
        if let snapshot {
            report = snapshot
            destination = LocalReceiver.endpoint(port: port)
            status = "Delivery unconfirmed. Retry to check the receiver."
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

    @discardableResult
    func newDraft(suggestCapture: Bool = true) async -> Bool {
        guard !busy, !capture.active else { return false }
        busy = true
        defer { busy = false }
        guard await flushDraft() else { return false }
        do {
            try await library?.deselect()
            reset()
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

    // Capture first. A cancelled or unsuccessful capture must not switch the
    // selected draft, and automatic suggestions must not fire a second time.
    func quickScreenshot(captureDisplay: @MainActor () async throws -> [Evidence]) async -> Bool {
        guard !busy, !capture.active else { return false }
        guard library != nil else {
            status = "Draft storage isn’t ready. Try New Feedback with Screenshot again after drafts load."
            return true
        }
        busy = true
        defer { busy = false }
        do {
            try Task.checkCancellation()
            let images = try await captureDisplay()
            try Task.checkCancellation()
            var fresh = Draft()
            try fresh.addCaptured(images)
            if images.count == 1 { fresh.place(images[0], at: nil) }
            guard await flushDraft() else {
                draftError = "Couldn’t save your existing draft. It remains open. Check local storage and try again."
                return !Task.isCancelled
            }
            try Task.checkCancellation()
            reset()
            port = presetPort ?? ""
            draft = fresh
            return true
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return false }
            status = (error as? Problem)?.localizedDescription ??
                "No screenshot. Check Screen Recording access and try again."
            return true
        }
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
