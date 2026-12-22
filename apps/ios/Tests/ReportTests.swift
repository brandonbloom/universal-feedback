import XCTest
import UFB
@testable import Feedback

private actor SyntheticReceiver: Transport {
    let loseReceipt: Bool
    init(loseReceipt: Bool = false) { self.loseReceipt = loseReceipt }
    var posts = 0
    var offsets: [Int] = []
    var manifest: Manifest?
    var offset = 0

    func perform(_ request: URLRequest) async throws -> Data {
        XCTAssertEqual(request.url?.host, "example.invalid")
        if request.httpMethod == "POST" {
            posts += 1
            if posts == 1 && loseReceipt { throw URLError(.timedOut) }
            manifest = try JSONDecoder().decode(Manifest.self, from: XCTUnwrap(request.httpBody))
        }
        let report = try XCTUnwrap(manifest)
        var reply: [String: Any] = ["id": report.id.uuidString, "received": "2026-12-20T12:00:00Z"]
        if request.httpMethod != "POST" {
            let file = try XCTUnwrap(report.artifacts.first)
            if request.httpMethod == "PUT" {
                XCTAssertEqual(request.url?.query, "offset=\(offset)")
                offsets.append(offset)
                if offsets.count == 2 { throw URLError(.networkConnectionLost) }
                offset += try XCTUnwrap(request.httpBody).count
            }
            let transfer: [String: Any] = ["id": file.id.uuidString, "offset": offset, "complete": offset == file.size]
            if request.httpMethod == "PUT" {
                reply = transfer
            } else {
                reply["manifest"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report))
                reply["transfers"] = [transfer]
                reply["notes"] = []
            }
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }
}

final class ReportTests: XCTestCase {
    func testReportingAppAndLegacyRetry() throws {
        let draft = Report(message: "An observation")
        let manifest = try draft.declaration()
        XCTAssertEqual(try XCTUnwrap(manifest.reportingApp), Bundle.main.infoDictionary?["CFBundleName"] as? String)
        XCTAssertEqual(try XCTUnwrap(manifest.reportingAppVersion), Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        XCTAssertNil(manifest.app)

        let old = ReportingApp(name: "Feedback", version: "0.0.1")
        var report = Report(producer: old, message: draft.message)
        let restored = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(try restored.declaration().reportingAppVersion, old.version)
        report = Report(producer: nil, message: draft.message)
        report.frozen = try report.declaration()
        let retry = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
        XCTAssertNil(retry.producer)
        XCTAssertNil(try retry.declaration().reportingApp)
        XCTAssertEqual(try retry.declaration().id, report.id)
    }

    func testEditableTitleAndExport() throws {
        var report = Report(subject: FeedbackTitle(text: "Filters", generated: true), message: "Search loses filters")
        XCTAssertEqual(try report.declaration().subjectSource, "generated")
        XCTAssertEqual(Entry(report).title, "Filters")
        let first = report.id
        XCTAssertFalse(try report.archive().isEmpty)
        XCTAssertEqual(try report.declaration().id, first)
        report.message = "Filters reset"
        XCTAssertNil(report.subject)
        XCTAssertNotEqual(try report.declaration().id, first)
        report.subject = FeedbackTitle(text: "Search filters")
        XCTAssertNil(try report.declaration().subjectSource)
        report.frozen = try report.declaration()
        report.subject = FeedbackTitle(text: "")
        XCTAssertEqual(try report.declaration().subject, "Search filters")
    }

    func testMissingAttachmentBeforeFirstSendOnly() throws {
        var report = Report(message: "See screenshot")
        XCTAssertEqual(report.sendChecks?.missing, .screenshot)
        try report.attach(Data([42]), name: "sample", type: "image/png")
        XCTAssertNil(report.sendChecks)
        report.files.removeAll()
        XCTAssertEqual(report.sendChecks?.missing, .screenshot)
        report.frozen = try report.declaration()
        XCTAssertNil(report.sendChecks)
    }

    func testReviewRequirements() throws {
        var report = Report()
        for value in ["", "http://example.invalid", "https://example.invalid/path",
                      "https://name@example.invalid", "https://example.invalid?token=test"] {
            report.destination = value
            XCTAssertThrowsError(try report.origin())
        }
        report.destination = "http://127.0.0.1:49212"
        XCTAssertNoThrow(try report.origin())
        report.message = "   "
        XCTAssertThrowsError(try report.declaration())
        XCTAssertThrowsError(try report.attach(Data(), name: "empty", type: "text/plain"))
        try report.attach(Data([42]), name: "sample", type: "text/plain")
        XCTAssertNil(try report.declaration().message)
        report.files.removeAll()
        XCTAssertThrowsError(try report.declaration())
    }

    @MainActor func testWriteOnly() async throws {
        let receiver = SyntheticReceiver()
        let report = Report(message: " Synthetic ", destination: "https://example.invalid")
        var latest = report
        try await report.send(transport: receiver, checkpoint: { latest = $0 }, progress: { _, _ in })
        XCTAssertTrue(latest.delivered)
        let manifest = await receiver.manifest
        XCTAssertEqual(manifest?.message, "Synthetic")
        XCTAssertNil(manifest?.app)
        XCTAssertEqual(manifest?.artifacts.count, 0)
    }

    @MainActor func testConfirmationOnlyForNewlyCompletedDelivery() async throws {
        var confirmation = SendConfirmation()
        let draft = Report(message: "Sample", destination: "https://example.invalid")
        var delivered = draft
        try await draft.send(transport: SyntheticReceiver()) { update in
            delivered = update
            XCTAssertFalse(confirmation.isPresented(for: update))
            if !update.delivered {
                confirmation.show(afterSaving: update)
                XCTAssertFalse(confirmation.isPresented(for: update))
            }
        } progress: { _, _ in }
        confirmation.show(afterSaving: delivered)
        XCTAssertTrue(confirmation.isPresented(for: delivered))
        XCTAssertFalse(confirmation.isPresented(for: draft))
        confirmation.showDetails()
        XCTAssertFalse(confirmation.isPresented(for: delivered))
    }

    @MainActor func testReceiptRetry() async throws {
        let receiver = SyntheticReceiver(loseReceipt: true)
        let report = Report(message: "Sample", destination: "https://example.invalid")
        var latest = report
        do {
            try await report.send(transport: receiver, checkpoint: { latest = $0 }, progress: { _, _ in })
            XCTFail("Expected timeout")
        } catch URLError.timedOut {}
        XCTAssertEqual(latest.frozen?.id, report.id)
        XCTAssertNil(latest.receipt)
        try await latest.send(transport: receiver, checkpoint: { latest = $0 }, progress: { _, _ in })
        XCTAssertEqual(latest.receipt?.id, report.id)
        XCTAssertTrue(latest.delivered)
    }

    @MainActor func testResumeFromDisk() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var report = Report()
        let chunk = 1 << 20
        try report.attach(Data(repeating: 1, count: chunk + 4), name: "fixture.bin", type: "application/octet-stream")
        try library.save(report)
        report = try library.load(report.id)
        XCTAssertNil(report.frozen)
        report.destination = "https://example.invalid"
        let receiver = SyntheticReceiver()
        do {
            try await report.send(transport: receiver, checkpoint: library.save, progress: { _, _ in })
            XCTFail("Expected interruption")
        } catch URLError.networkConnectionLost {}
        let reopened = Library(folder: folder)
        try reopened.reload()
        let pending = try reopened.load(report.id)
        XCTAssertEqual(pending.receipt?.id, report.id)
        XCTAssertFalse(pending.delivered)
        try await pending.send(transport: receiver, checkpoint: reopened.save, progress: { _, _ in })
        let posts = await receiver.posts
        let offsets = await receiver.offsets
        XCTAssertEqual(posts, 1)
        XCTAssertEqual(offsets, [0, chunk, chunk])
        XCTAssertTrue(try reopened.load(report.id).delivered)
        try reopened.delete(report.id)
        XCTAssertThrowsError(try reopened.load(report.id))
    }
}

final class DraftSnapshotTests: XCTestCase {
    func testCleanNewDraftAndRevertedChanges() throws {
        var report = Report(destination: Household.origin.absoluteString)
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
        report.destination = Household.origin.absoluteString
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
        report.frozen = try report.declaration()
        XCTAssertFalse(original.risksLosingEdits(in: report))
    }
}

final class DestinationTests: XCTestCase {
    func testPresetOnlyAppliesToNewDrafts() throws {
        let draft = Report(message: "note", destination: "https://example.invalid:8443")
        let bytes = try JSONEncoder().encode(draft)
        XCTAssertEqual(Report.newDraft(useHousehold: true).destination, Household.origin.absoluteString)
        XCTAssertEqual(Report.newDraft(useHousehold: false).destination, "")
        let restored = try JSONDecoder().decode(Report.self, from: bytes)
        XCTAssertEqual(try restored.origin().absoluteString, draft.destination)
        XCTAssertNil(try restored.sendWarning())
    }

    func testLocalWarningsNameTheDestinationWithoutEchoingEvidence() throws {
        var draft = Report(message: "note", destination: "https://example.invalid:8443")
        try draft.attach(Data("person@example.org".utf8), name: "file.txt", type: "text/plain")
        let warning = try XCTUnwrap(draft.sendWarning())
        XCTAssertTrue(warning.contains(draft.destination))
        XCTAssertTrue(warning.contains("attached file"))
        XCTAssertTrue(warning.contains("private address"))
        XCTAssertFalse(warning.contains("person@example.org"))
        draft.destination = Household.origin.absoluteString
        XCTAssertNil(try draft.sendWarning())
        draft.destination = "https://other.invalid"
        draft.files = []
        draft.message = "See screenshot, account person@example.org"
        let combined = try XCTUnwrap(draft.sendWarning())
        XCTAssertTrue(combined.contains("screenshot"))
        XCTAssertTrue(combined.contains("private address"))
        draft.destination = "http://other.invalid"
        XCTAssertThrowsError(try draft.sendWarning())
    }

    @MainActor func testRetryCannotChangeOrigin() async throws {
        let draft = Report(message: "note", destination: "https://example.invalid")
        var pending = draft
        do {
            try await draft.send(transport: SyntheticReceiver(loseReceipt: true), checkpoint: { pending = $0 },
                                 progress: { _, _ in })
            XCTFail("Expected interrupted delivery")
        } catch URLError.timedOut {}
        XCTAssertEqual(try pending.origin(), try draft.origin())
        pending.destination = "https://other.invalid"
        XCTAssertThrowsError(try pending.origin())
    }
}

final class DraftRecoveryTests: XCTestCase {
    @MainActor func testRecoveredDraftSurvivesReloadAndDiscardRestoresPriorCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let library = Library(folder: folder)
        try library.reload()
        defer { try? FileManager.default.removeItem(at: folder) }
        var recovery = DraftRecovery()
        var draft = Report(message: "original", destination: Household.origin.absoluteString)
        try library.save(draft)
        draft.message = "updated"
        try draft.attach(Data([1]), name: "photo.png", type: "image/png")
        try recovery.update(draft, dirty: true, in: library)
        draft.message = "edited again"
        try recovery.update(draft, dirty: true, in: library)
        let restored = Library(folder: folder)
        try restored.reload()
        XCTAssertEqual(restored.entries.count, 1)
        XCTAssertEqual(try restored.load(draft.id).message, draft.message)
        XCTAssertEqual(try restored.load(draft.id).files.first?.bytes, Data([1]))
        try recovery.discard(draft.id, in: library)
        XCTAssertEqual(try library.load(draft.id).message, "original")
        XCTAssertTrue(try library.load(draft.id).files.isEmpty)
    }

    @MainActor func testNewDraftUndoAndLockedReportDoNotLeaveRecoveryCopies() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let library = Library(folder: folder)
        try library.reload()
        defer { try? FileManager.default.removeItem(at: folder) }
        var recovery = DraftRecovery()
        var draft = Report(message: "hello", destination: "https://user@example.invalid")
        try recovery.update(draft, dirty: true, in: library)
        XCTAssertEqual(try library.load(draft.id).destination, "")
        try recovery.update(draft, dirty: false, in: library)
        XCTAssertFalse(recovery.active)
        XCTAssertTrue(library.entries.isEmpty)
        draft.frozen = try draft.declaration()
        try recovery.update(draft, dirty: true, in: library)
        XCTAssertTrue(library.entries.isEmpty)
    }
}

final class ShortcutTests: XCTestCase {
    @MainActor
    func testComposeKeepsDraftAndDoesNotReplaceOpenEditor() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let presentation = FeedbackPresentation(library: library)
        try presentation.compose("Dictated text", useHousehold: true)
        let draft = try XCTUnwrap(presentation.selected)
        XCTAssertEqual(try library.load(draft.id).message, "Dictated text")
        XCTAssertEqual(draft.destination, Household.origin.absoluteString)
        XCTAssertNil(draft.frozen)
        XCTAssertNil(draft.receipt)
        XCTAssertThrowsError(try presentation.compose("Another", useHousehold: false))
        XCTAssertEqual(presentation.selected?.id, draft.id)
        presentation.selected = nil
        try presentation.compose("", useHousehold: false)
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
        XCTAssertEqual(try copy.declaration().message,
                       "First.\n\n![screenshot.png](artifacts/\(picture.id.uuidString.lowercased()))\n\nThen.")
        XCTAssertEqual(copy.title, "First.\n\nThen.")
        try report.remove(picture)
        XCTAssertEqual(report.message, "First.\n\nThen.")
        XCTAssertEqual(report.files.map(\.info.name), ["notes.txt"])
    }

    func testAnnotationRoundTripAndRemoval() throws {
        var report = Report()
        try report.attach(Data([1]), name: "clip.mp4", type: "video/mp4")
        let clip = report.files[0]
        let note = MediaComment(artifactID: clip.id, comment: "Pause", startMS: 25, endMS: 500)
        report.files = try report.files.replacingComments([note], limit: 16 << 20)
        let copy = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(try copy.files.comments().first?.artifactID, clip.id)
        XCTAssertEqual(try copy.files.comments().first?.endMS, 500)
        XCTAssertTrue(try copy.files.removing(clip, limit: 16 << 20).isEmpty)
        XCTAssertThrowsError(try copy.files.replacingComments([note], limit: 10))
        XCTAssertFalse(try report.archive().isEmpty)
    }
}
