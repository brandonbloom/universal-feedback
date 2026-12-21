import Foundation

struct Entry: Identifiable {
    let id: UUID
    let title: String
    let modified: Date
    let status: String
    let tracked: HouseholdReport?

    init(_ report: Report) {
        tracked = HouseholdReport(report)
        id = report.id
        title = report.title
        modified = report.modified
        status = report.delivered ? "Sent" : report.receipt != nil ? "Files pending" :
            report.frozen != nil ? "Awaiting receipt" : "Draft"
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

    func load(_ id: UUID) throws -> Report {
        try JSONDecoder().decode(Report.self, from: Data(contentsOf: folder.appending(path: id.uuidString)))
    }

    func save(_ report: Report) throws {
        var copy = report
        copy.modified = Date()
        try JSONEncoder().encode(copy).write(to: folder.appending(path: copy.id.uuidString),
                                           options: [.atomic, .completeFileProtection])
        entries.removeAll { $0.id == copy.id }
        entries.insert(Entry(copy), at: 0)
    }

    func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: folder.appending(path: id.uuidString))
        entries.removeAll { $0.id == id }
    }
}
