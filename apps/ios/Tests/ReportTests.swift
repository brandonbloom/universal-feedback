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
        XCTAssertEqual(try report.declaration().titleSource, "generated")
        XCTAssertEqual(Entry(report).title, "Filters")
        let first = report.id
        XCTAssertFalse(try report.archive().isEmpty)
        XCTAssertEqual(try report.declaration().id, first)
        report.message = "Filters reset"
        XCTAssertNil(report.subject)
        XCTAssertNotEqual(try report.declaration().id, first)
        report.subject = FeedbackTitle(text: "Search filters")
        XCTAssertNil(try report.declaration().titleSource)
        report.frozen = try report.declaration()
        report.subject = FeedbackTitle(text: "")
        XCTAssertEqual(try report.declaration().title, "Search filters")
    }

    func testMissingAttachmentBeforeFirstSendOnly() throws {
        var report = Report(message: "See screenshot")
        XCTAssertEqual(report.missingAttachment, .screenshot)
        try report.attach(Data([42]), name: "sample", type: "image/png")
        XCTAssertNil(report.missingAttachment)
        report.files.removeAll()
        XCTAssertEqual(report.missingAttachment, .screenshot)
        report.frozen = try report.declaration()
        XCTAssertNil(report.missingAttachment)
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
