import XCTest
import UFB
@testable import UFBApp
@testable @_spi(Apps) import UFBUI

func answer(_ request: URLRequest, _ body: [String: Any], status: Int = 200) throws -> (Data, HTTPURLResponse) {
    (try JSONSerialization.data(withJSONObject: body),
     try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status, httpVersion: nil, headerFields: nil)))
}

/// A site in memory that can lose its first answer.
private actor SyntheticReceiver {
    let loseReceipt: Bool
    init(loseReceipt: Bool = false) { self.loseReceipt = loseReceipt }
    var bodies = [Data]()

    nonisolated var connection: Connection { Connection { try await self.perform($0) } }

    private func perform(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        XCTAssertEqual(request.url?.absoluteString, "https://example.invalid/feedback")
        bodies.append(try XCTUnwrap(request.httpBody))
        if bodies.count == 1 && loseReceipt { throw URLError(.timedOut) }
        return try answer(request, ["ref": "#1"], status: 201)
    }
}

private let site: Site = {
    var site = Site()
    site.visibility = .private
    site.send = Site.Destination(url: URL(string: "https://example.invalid/feedback")!)
    return site
}()

final class ReportTests: XCTestCase {
    func testReportingAppSurvivesRetry() throws {
        let draft = Report(message: "An observation")
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(try draft.written().fields,
                       ["via": "\(info["CFBundleName"]!) \(info["CFBundleShortVersionString"]!)"])

        let old = ReportingApp(name: "Feedback", version: "0.0.1")
        var report = Report(producer: old, message: draft.message)
        let restored = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(try restored.written().fields["via"], "Feedback 0.0.1")
        report = Report(producer: nil, message: draft.message)
        report.frozen = try report.sentCopy()
        let retry = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
        XCTAssertNil(retry.producer)
        XCTAssertEqual(try retry.written(), try report.written())
    }

    // Saved by an app from before the format changed.
    func testReadsAnOlderLibrary() throws {
        let id = "82d1c1e9-217a-431e-980f-f1e16f534135", file = "ad5c44ec-39ed-422d-811d-cdd884676870"
        let json = """
            {"id": "\(id)", "message": "See", "destination": "https://example.invalid", "delivered": true, "modified": 1,
             "files": [{"info": {"id": "\(file)", "name": "a.txt", "mediaType": "text/plain", "sha256": "0", "size": 1,
                                 "profile": "file"}, "bytes": "QQ=="}],
             "frozen": {"$schema": "old", "id": "\(id)", "message": "See", "subject": "Title", "artifacts": []},
             "receipt": {"id": "\(id)", "received": "2026-12-20T12:00:00Z"}}
            """
        let report = try JSONDecoder().decode(Report.self, from: Data(json.utf8))
        XCTAssertEqual(report.title, "Title")
        XCTAssertEqual(report.receipt?.received, "2026-12-20T12:00:00Z")
        XCTAssertEqual(try report.written().files, ["attachments/a.txt": Data("A".utf8)])
        XCTAssertTrue(report.notes.isEmpty)
    }

    func testEditableTitleAndExport() throws {
        var report = Report(subject: FeedbackTitle(text: "Filters", generated: true), message: "Search loses filters")
        XCTAssertEqual(try report.written().fields["subject"], "Filters")
        XCTAssertEqual(Entry(report).title, "Filters")
        let first = report.id
        XCTAssertFalse(try report.archive().isEmpty)
        XCTAssertEqual(try report.written().id, first)
        report.message = "Filters reset"
        XCTAssertNil(report.subject)
        XCTAssertNotEqual(try report.written().id, first)
        report.subject = FeedbackTitle(text: "Search filters")
        report.frozen = try report.sentCopy()
        report.subject = FeedbackTitle(text: "")
        XCTAssertEqual(try report.written().fields["subject"], "Search filters")
    }

    func testReviewRequirements() throws {
        var report = Report()
        for value in ["", "http://example.invalid", "https://example.invalid/path",
                      "https://name@example.invalid", "https://example.invalid?token=test", "example"] {
            report.destination = value
            XCTAssertThrowsError(try report.origin())
        }
        report.destination = "http://127.0.0.1:49212"
        XCTAssertNoThrow(try report.origin())
        report.destination = "example.invalid"
        XCTAssertEqual(try report.origin().absoluteString, "https://example.invalid")
        report.message = "   "
        XCTAssertThrowsError(try report.written())
        XCTAssertThrowsError(try report.attach(Data(), name: "empty", type: "text/plain"))
        try report.attach(Data([42]), name: "sample", type: "text/plain")
        XCTAssertEqual(try report.written().message, "")
        report.files.removeAll()
        XCTAssertThrowsError(try report.written())
    }

    @MainActor func testSendsReadableText() async throws {
        let receiver = SyntheticReceiver()
        let report = Report(message: " Synthetic ", destination: "example.invalid")
        var latest = report
        try await report.send(to: site, using: receiver.connection) { latest = $0 }
        XCTAssertTrue(latest.delivered)
        XCTAssertEqual(latest.receipt?.ref, "#1")
        let bodies = await receiver.bodies
        XCTAssertEqual(bodies, [Data(try report.written().markdown.utf8)])
        XCTAssertTrue(String(decoding: bodies[0], as: UTF8.self).hasSuffix("\n---\nSynthetic"))
    }

    @MainActor func testConfirmationOnlyForNewlyCompletedDelivery() async throws {
        var confirmation = SendConfirmation()
        let draft = Report(message: "Sample", destination: "https://example.invalid")
        var delivered = draft
        try await draft.send(to: site, using: SyntheticReceiver().connection) { update in
            delivered = update
            XCTAssertFalse(confirmation.isPresented(for: update))
            if !update.delivered {
                confirmation.show(afterSaving: update)
                XCTAssertFalse(confirmation.isPresented(for: update))
            }
        }
        confirmation.show(afterSaving: delivered)
        XCTAssertTrue(confirmation.isPresented(for: delivered))
        XCTAssertFalse(confirmation.isPresented(for: draft))
        confirmation.showDetails()
        XCTAssertFalse(confirmation.isPresented(for: delivered))
    }

    @MainActor func testRetryFromDiskSendsTheSameReport() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var report = Report(destination: "https://example.invalid")
        try report.attach(Data(repeating: 1, count: 1 << 20), name: "fixture.bin", type: "application/octet-stream")
        try library.save(report)
        report = try library.load(report.id)
        XCTAssertNil(report.frozen)
        let receiver = SyntheticReceiver(loseReceipt: true)
        do {
            try await report.send(to: site, using: receiver.connection, checkpoint: library.save)
            XCTFail("Expected timeout")
        } catch URLError.timedOut {}
        let reopened = Library(folder: folder)
        try reopened.reload()
        let pending = try reopened.load(report.id)
        XCTAssertEqual(pending.frozen?.id, report.id)
        XCTAssertNil(pending.receipt)
        XCTAssertFalse(pending.delivered)
        var moved = site
        moved.send = Site.Destination(url: URL(string: "https://other.invalid/feedback")!)
        do {
            try await pending.send(to: moved, using: receiver.connection) { _ in XCTFail() }
            XCTFail("Sent a retry somewhere else")
        } catch Issue.moved {}
        try await pending.send(to: site, using: receiver.connection, checkpoint: reopened.save)
        let bodies = await receiver.bodies
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(bodies.first, bodies.last)
        XCTAssertTrue(try reopened.load(report.id).delivered)
        try reopened.delete(report.id)
        XCTAssertThrowsError(try reopened.load(report.id))
    }
}

final class DraftSnapshotTests: XCTestCase {
    func testCleanNewDraftAndRevertedChanges() throws {
        var report = Report(destination: sampleTracker.origin.absoluteString)
        let saved = DraftSnapshot(report)
        XCTAssertFalse(saved.risksLosingEdits(in: report))
        report.message = "changed"
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        report.message = ""
        report.subject = FeedbackTitle(text: "title")
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        report.subject = FeedbackTitle(text: "")
        XCTAssertFalse(saved.risksLosingEdits(in: report))
        report.destination = ""
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        report.destination = sampleTracker.origin.absoluteString
        try report.attach(Data([1]), name: "sample", type: "application/octet-stream")
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        report.files.removeAll()
        XCTAssertFalse(saved.risksLosingEdits(in: report))
    }

    func testReopenedDraftAndSuggestion() throws {
        var report = Report(message: "Saved text")
        let saved = DraftSnapshot(report)
        report.subject = FeedbackTitle(text: "Suggestion", generated: true)
        XCTAssertFalse(saved.risksLosingEdits(in: report))
        report.subject?.generated = false
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        let checkpoint = DraftSnapshot(report)
        XCTAssertFalse(checkpoint.risksLosingEdits(in: report))
        report.message = ""
        XCTAssertTrue(checkpoint.risksLosingEdits(in: report))
    }

    func testRetryStaysLockedAndDismissible() throws {
        let original = DraftSnapshot(Report())
        var report = Report(message: "ready")
        report.frozen = try report.sentCopy()
        XCTAssertFalse(original.risksLosingEdits(in: report))
    }
}

final class DestinationTests: XCTestCase {
    override func setUp() { useSampleTracker(usual: true) }
    override func tearDown() { forgetTrackers() }

    func testPresetOnlyAppliesToNewDrafts() throws {
        let draft = Report(message: "note", destination: "https://example.invalid:8443")
        let bytes = try JSONEncoder().encode(draft)
        XCTAssertEqual(Report.newDraft().destination, sampleTracker.origin.absoluteString)
        Trackers.usual = nil
        XCTAssertEqual(Report.newDraft().destination, "")
        let restored = try JSONDecoder().decode(Report.self, from: bytes)
        XCTAssertEqual(try restored.origin().absoluteString, draft.destination)
    }

    func testDestinationIconTracksTheCurrentAddress() {
        var draft = Report.newDraft()
        XCTAssertEqual(draft.destinationIcon, .household)
        draft.destinationText = "sam@example.org"
        XCTAssertEqual(draft.destinationIcon, .email)
        draft.destinationText = "example.org"
        XCTAssertEqual(draft.destinationIcon, .website)
        draft.destinationText = "http://127.0.0.1:57704"
        XCTAssertEqual(draft.destinationIcon, .local)
        draft.destinationText = "owner/repo"
        XCTAssertEqual(draft.destinationIcon, .github)
        draft.destinationText = "owner/"
        XCTAssertNil(draft.destinationIcon)
        draft.destinationText = ""
        XCTAssertNil(draft.destinationIcon)
    }

    func testDestinationErrorOnlyAfterEditingAnOrdinaryAddress() {
        var draft = Report(destination: " ")
        XCTAssertNil(draft.destinationError(editing: false))
        draft.destinationText = "owner/"
        XCTAssertNil(draft.destinationError(editing: true))
        XCTAssertNotNil(draft.destinationError(editing: false))
        draft.destinationText = "owner/repo"
        XCTAssertNil(draft.destinationError(editing: false))
        draft.destinationText = "owner/"
        draft.security = true
        XCTAssertNil(draft.destinationError(editing: false))
        draft.security = false
        draft.destinationText = "sam@example.org"
        XCTAssertNil(draft.destinationError(editing: false))
    }

    func testTypingATrackersAddress() {
        var draft = Report.newDraft()
        XCTAssertEqual(draft.destinationText, "tracker.example.net")
        draft.destinationText = "tracker.example.ne"
        XCTAssertEqual(draft.destination, "tracker.example.ne")
        XCTAssertNil(draft.tracker)
        draft.destinationText = "tracker.example.net "
        XCTAssertEqual(draft.tracker, sampleTracker)
        draft.destinationText = "sam@example.org"
        XCTAssertEqual(draft.email, "sam@example.org")
    }

    @MainActor func testAutosaveKeepsOnlyTheCanonicalDestination() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var draft = Report(message: "Sample", destination: "https://github.com/Owner/Repo/issues/new?body=private")
        try library.keep(draft)
        let saved = try library.load(draft.id)
        XCTAssertEqual(saved.destination, "ufb+github://github.com/owner/repo")
        XCTAssertEqual(saved.destinationText, "owner/repo")
        XCTAssertEqual(saved.destinationIcon, .github)
        XCTAssertThrowsError(try saved.origin())
        XCTAssertEqual(library.repositories(), ["owner/repo"])
        draft.security = true
        try library.save(draft)
        XCTAssertTrue(library.repositories().isEmpty)
    }

    @MainActor func testLearnsWhereOlderVersionsSent() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        for (address, sent) in [("alex@example.org", true), ("sam@example.org", true), ("Alex@example.org", true),
                                ("unsent@example.org", false), (sampleTracker.origin.absoluteString, true)] {
            var report = Report(message: "Sample", destination: address)
            report.delivered = sent
            try library.save(report)
        }
        let suite = "tests." + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let choices = Choices(defaults)
        choices.learn(from: library)
        XCTAssertEqual(Set(choices.destinations.map(\.id)),
                       ["mailto:alex@example.org", "mailto:sam@example.org", sampleTracker.origin.absoluteString + "#private"])
        XCTAssertEqual(choices["mailto:alex@example.org"]?.count, 2)
        // Forgetting one is final, even though its report is still here.
        choices.forget("mailto:sam@example.org")
        let later = Choices(defaults)
        later.learn(from: library)
        XCTAssertNil(later["mailto:sam@example.org"])
    }

    @MainActor func testRetryCannotChangeOrigin() async throws {
        let draft = Report(message: "note", destination: "https://example.invalid")
        var pending = draft
        do {
            try await draft.send(to: site, using: SyntheticReceiver(loseReceipt: true).connection) { pending = $0 }
            XCTFail("Expected interrupted delivery")
        } catch URLError.timedOut {}
        XCTAssertEqual(try pending.origin(), try draft.origin())
        pending.destination = "https://other.invalid"
        XCTAssertThrowsError(try pending.origin())
    }
}

final class AutosaveTests: XCTestCase {
    @MainActor private func emptyLibrary() throws -> Library {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        return library
    }

    @MainActor func testKeepsTheLatestWordsAndFiles() throws {
        let library = try emptyLibrary()
        var draft = Report(message: "original", destination: sampleTracker.origin.absoluteString)
        try library.keep(draft)
        draft.message = "updated"
        try draft.attach(Data([1]), name: "photo.png", type: "image/png")
        try library.keep(draft)
        let reopened = Library(folder: library.folder)
        try reopened.reload()
        XCTAssertEqual(reopened.entries.count, 1)
        XCTAssertEqual(try reopened.load(draft.id).message, "updated")
        XCTAssertEqual(try reopened.load(draft.id).files.first?.bytes, Data([1]))
    }

    @MainActor func testDropsAnEmptyDraft() throws {
        let library = try emptyLibrary()
        var draft = Report(destination: sampleTracker.origin.absoluteString)
        try library.keep(draft)
        XCTAssertTrue(library.entries.isEmpty)
        draft.message = "hello"
        try library.keep(draft)
        draft.message = " \n"
        draft.subject = FeedbackTitle(text: "Suggestion", generated: true)
        try library.keep(draft)
        XCTAssertTrue(library.entries.isEmpty)
        XCTAssertThrowsError(try library.load(draft.id))
        draft.subject = FeedbackTitle(text: "Typed")
        try library.keep(draft)
        XCTAssertEqual(library.entries.count, 1)
    }

    @MainActor func testLeavesOutAnUnfinishedAddress() throws {
        let library = try emptyLibrary()
        let draft = Report(message: "hello", destination: "https://user@example.invalid")
        try library.keep(draft)
        XCTAssertEqual(try library.load(draft.id).destination, "")
    }

    @MainActor func testNeverTouchesALockedReport() throws {
        let library = try emptyLibrary()
        var draft = Report(message: "hello", destination: sampleTracker.origin.absoluteString)
        draft.frozen = try draft.sentCopy()
        try library.keep(draft)
        XCTAssertTrue(library.entries.isEmpty)
    }
}

final class ShortcutTests: XCTestCase {
    override func setUp() { useSampleTracker(usual: true) }
    override func tearDown() { forgetTrackers() }

    @MainActor
    func testComposeKeepsDraftAndDoesNotReplaceOpenEditor() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let presentation = FeedbackPresentation(library: library)
        try presentation.compose("Dictated text")
        let draft = try XCTUnwrap(presentation.selected)
        XCTAssertEqual(try library.load(draft.id).message, "Dictated text")
        XCTAssertEqual(draft.destination, sampleTracker.origin.absoluteString)
        XCTAssertNil(draft.frozen)
        XCTAssertNil(draft.receipt)
        XCTAssertThrowsError(try presentation.compose("Another"))
        XCTAssertEqual(presentation.selected?.id, draft.id)
        presentation.selected = nil
        Trackers.usual = nil
        try presentation.compose("")
        XCTAssertEqual(presentation.selected?.destination, "")
        XCTAssertEqual(library.entries.count, 1)
    }
}

final class MediaAttachmentTests: XCTestCase {
    func testPictureKeepsItsPlaceThroughSavingAndRemoval() throws {
        var report = Report(message: "First. Then.")
        try report.attach(sampleScreenshot(), name: "screenshot.png", type: "image/png")
        try report.attach(Data([1]), name: "notes.txt", type: "text/plain")
        let picture = report.files[0]
        XCTAssertEqual(report.place(picture, at: MessagePosition(offset: 6)), MessagePosition(after: picture.id))
        XCTAssertNil(report.place(report.files[1], at: nil), "Other files stay in the list")
        let copy = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(copy.document, report.document)
        XCTAssertEqual(try copy.written().message,
                       "First.\n\n![screenshot.png](<attachments/screenshot.png>)\n\nThen.")
        XCTAssertEqual(copy.title, "First.\n\nThen.")
        report.remove(picture)
        XCTAssertEqual(report.message, "First.\n\nThen.")
        XCTAssertEqual(report.files.map(\.info.name), ["notes.txt"])
    }

    func testAnnotationRoundTripAndRemoval() throws {
        var report = Report()
        try report.attach(Data([1]), name: "clip.mp4", type: "video/mp4")
        let clip = report.files[0]
        report.notes = [FileNote(file: clip.id, comment: "Pause", startMS: 25, endMS: 500)]
        var copy = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(copy.notes, report.notes)
        let comments = try XCTUnwrap(copy.written().files[FileComment.path])
        XCTAssertTrue(String(decoding: comments, as: UTF8.self).contains("attachments/clip.mp4"))
        copy.remove(clip)
        XCTAssertTrue(copy.files.isEmpty && copy.notes.isEmpty)
    }
}
