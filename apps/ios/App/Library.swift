import Foundation

struct Entry: Identifiable {
    let id: UUID
    let title: String
    let modified: Date
    let status: String
    let reference: UUID?
    let tracked: HouseholdReport?
    /// A finished destination or a repository chosen for a saved draft.
    let destination: String?
    /// The destination to show, if there is one yet.
    let place: String?
    let files: Int
    let delivered: Bool
    /// It was sent, but the receiver hasn’t said so.
    let unconfirmed: Bool

    init(_ report: Report) {
        reference = report.receipt == nil ? nil : report.frozen?.id
        tracked = HouseholdReport(report)
        if let repository = report.repository {
            destination = report.security ? nil : repository.name
        } else {
            destination = report.delivered && !Household.matches(try? report.origin()) ? report.destination : nil
        }
        place = report.destinationName.isEmpty ? nil : report.destinationName
        files = report.files.count
        delivered = report.delivered
        unconfirmed = report.frozen != nil && !report.delivered
        id = report.id
        title = report.title
        modified = report.modified
        status = report.delivered ? "Sent" : report.frozen != nil ? "Unconfirmed" : "Draft"
    }
}

@MainActor @Observable final class Library {
    let folder: URL
    var entries: [Entry] = []

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Feedback")) {
        self.folder = folder
    }

    func reload() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var directory = folder
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
            .map { try Entry(load($0)) }.sorted { $0.modified > $1.modified }
    }

    /// The people and sites this person wrote to last. Deleting a report removes its suggestion.
    func recentDestinations() -> [String] {
        var seen = Set<String>()
        return Array(entries.compactMap(\.destination).filter { seen.insert($0.lowercased()).inserted }.prefix(5))
    }

    func load(_ id: UUID) throws -> Report {
        try JSONDecoder().decode(Report.self, from: Data(contentsOf: folder.appending(path: id.uuidString)))
    }

    func save(_ report: Report) throws {
        var copy = report
        if let repository = copy.repository { copy.destination = repository.url.absoluteString }
        copy.modified = Date()
        try JSONEncoder().encode(copy).write(to: folder.appending(path: copy.id.uuidString),
                                           options: [.atomic, .completeFileProtection])
        entries.removeAll { $0.id == copy.id }
        entries.insert(Entry(copy), at: 0)
    }

    /// Save a draft as it stands. One with nothing in it isn’t kept.
    func keep(_ draft: Report) throws {
        guard draft.frozen == nil else { return }
        if draft.isBlank {
            if entries.contains(where: { $0.id == draft.id }) { try delete(draft.id) }
            return
        }
        var copy = draft
        // Don't store credentials pasted into an unfinished URL.
        if copy.repository == nil, copy.email == nil, (try? copy.origin()) == nil { copy.destination = "" }
        try save(copy)
    }

    /// What the person added to a sent report. Each addition is a report too, kept in a folder of its own.
    func replies(to id: UUID) -> Library {
        Library(folder: folder.appending(path: "Replies").appending(path: id.uuidString))
    }

    // Keep a share until its draft is saved. A repeated import must not replace later edits.
    @discardableResult func receive(_ inbox: SharedInbox, useHousehold: Bool) throws -> UUID? {
        let pending = try inbox.pending()
        guard !pending.isEmpty else { return nil }
        try reload()
        var newest: UUID?
        var failure: Error?
        for id in pending {
            do {
                if !entries.contains(where: { $0.id == id }) {
                    let shared = try inbox.load(id)
                    var report = Report.newDraft(useHousehold: useHousehold)
                    report.id = id
                    report.message = shared.message
                    for file in shared.files {
                        try report.attach(inbox.bytes(file, in: id), name: file.name, type: file.type)
                    }
                    if report.files.count == 1 { report.place(report.files[0], at: nil) }
                    try save(report)
                }
                newest = id
                try inbox.remove(id)
            } catch { failure = error }
        }
        if let failure { throw failure }
        return newest
    }

    /// Keep what was sent, except a security problem. It could stay unfixed for a while.
    func finish(_ report: Report) throws {
        guard report.security else { return try save(report) }
        if entries.contains(where: { $0.id == report.id }) { try delete(report.id) }
    }

    func delete(_ id: UUID) throws {
        let replies = replies(to: id).folder
        if FileManager.default.fileExists(atPath: replies.path) { try FileManager.default.removeItem(at: replies) }
        try FileManager.default.removeItem(at: folder.appending(path: id.uuidString))
        entries.removeAll { $0.id == id }
    }
}
