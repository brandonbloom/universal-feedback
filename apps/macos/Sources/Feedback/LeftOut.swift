import Foundation

/// What a draft still offered when its report was sent. The person can add it later.
struct LeftOut: Sendable {
    var screenshot: Evidence?
    var app: SelectedApp?
    var isEmpty: Bool { screenshot == nil && app == nil }
}

/// Keeps unsent items on this Mac for a while. Nothing here leaves it until someone adds it to a reply.
actor LeftOutStore {
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60
    private let store: DraftStore

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("com.fulbloom.ufb.mac/Unsent")) {
        store = DraftStore(directory: directory)
    }

    func keep(_ items: LeftOut, for report: UUID, since date: Date = Date()) throws {
        guard !items.isEmpty else { return try store.delete(report) }
        var draft = Draft()
        draft.app = items.app
        if let screenshot = items.screenshot { draft.append([screenshot]) }
        try store.save(draft, id: report, port: "", modified: date)
    }

    func items(for report: UUID) -> LeftOut? {
        guard entry(report) != nil, let draft = try? store.load(report).draft else { return nil }
        return LeftOut(screenshot: draft.files.first, app: draft.app)
    }

    /// Takes out what the person has sent since. The rest keeps its age.
    func remove(_ sent: Draft, from report: UUID) throws {
        guard let date = entry(report)?.modified, var items = items(for: report) else { return }
        if let id = items.screenshot?.id, sent.files.contains(where: { $0.id == id }) { items.screenshot = nil }
        if items.app == sent.app { items.app = nil }
        try keep(items, for: report, since: date)
    }

    func prune(keeping reports: Set<UUID>, now: Date = Date()) throws {
        for entry in try store.entries()
            where !reports.contains(entry.id) || now.timeIntervalSince(entry.modified) > Self.lifetime {
            try store.delete(entry.id)
        }
    }

    private func entry(_ report: UUID) -> DraftEntry? { try? store.entries().first { $0.id == report } }
}
