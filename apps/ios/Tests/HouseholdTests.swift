import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

private let site: Site = {
    var site = Site()
    site.send = Site.Destination(url: URL(string: "https://feedback.fulbloom.com/feedback")!)
    return site
}()

final class HouseholdTests: XCTestCase {
    func testCredentialBoundToTracker() throws {
        let access = try XCTUnwrap(HouseholdAccess(signIn: sampleSignIn(resource: "https://feedback.fulbloom.com/")))
        XCTAssertFalse(access.onDevice)
        XCTAssertNil(HouseholdAccess(signIn: try sampleSignIn(resource: "https://feedback.example.net/")))
        XCTAssertNil(HouseholdAccess(signIn: try sampleSignIn(resource: "https://feedback.fulbloom.com/", seconds: -10)))
        for url in ["https://fulbloom.cloudflareaccess.com/feedback", "https://other.example/feedback",
                    "http://localhost:57704/feedback", "https://feedback.fulbloom.com/sync/pending",
                    "https://feedback.fulbloom.com:8443/feedback", "https://feedback.fulbloom.com",
                    "https://feedback.fulbloom.com.example.org/feedback", "http://feedback.fulbloom.com/feedback",
                    "https://example.org@feedback.fulbloom.com/feedback"] {
            XCTAssertThrowsError(try access.authorized(URLRequest(url: XCTUnwrap(URL(string: url)))), url)
        }
        for path in ["feedback", ".well-known/ufb.json", "reports/1/files/attachments%2Fa.png"] {
            XCTAssertNoThrow(try access.authorized(URLRequest(url: XCTUnwrap(URL(string: "https://feedback.fulbloom.com/" + path)))))
        }
    }

    @MainActor func testAuthenticationFailurePreservesRetry() async throws {
        let unauthorized = Connection { try answer($0, [:], status: 302) }
        let report = Report(message: "hello", destination: Household.origin.absoluteString)
        let reporter = String(repeating: "a", count: 64)
        var checkpoint: Report?
        do {
            try await report.send(to: site, using: unauthorized, reporter: reporter) { checkpoint = $0 }
            XCTFail("Expected sign-in to be required")
        } catch { XCTAssertTrue(Household.isLoginFailure(error)) }
        let frozen = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(XCTUnwrap(checkpoint)))
        XCTAssertEqual(frozen.householdReporter, reporter)
        XCTAssertFalse(try frozen.written().markdown.contains(reporter))
        for wrong in [nil, "malformed", String(repeating: "b", count: 64)] {
            do {
                try await frozen.send(to: site, using: unauthorized, reporter: wrong) { _ in XCTFail("Changed frozen report") }
                XCTFail("Retry under another account")
            } catch Issue.account {}
        }
        XCTAssertEqual(checkpoint?.frozen?.id, report.id)
        XCTAssertEqual(checkpoint?.destination, report.destination)
        XCTAssertFalse(try XCTUnwrap(checkpoint).delivered)
        XCTAssertTrue(Household.isLoginFailure(Issue.signedOut))
        XCTAssertFalse(Household.isLoginFailure(URLError(.timedOut)))
    }
}

extension HouseholdTests {
    @MainActor func testFollowUpUsesReceiptAndOnlyOriginalHouseholdAccount() async throws {
        var draft = Report(message: "sample", destination: Household.origin.absoluteString)
        let submitted = UUID()
        draft.submissionID = submitted
        let reporter = String(repeating: "a", count: 64)
        let address = "https://feedback.fulbloom.com/reports/\(submitted.uuidString.lowercased())"
        let tracker = Connection { request in
            if request.httpMethod == "POST" { return try answer(request, ["report": address], status: 201) }
            XCTAssertEqual(request.url?.absoluteString, address)
            return try answer(request, ["report": address, "received": "2026-12-20T12:00:00Z", "needsReply": true])
        }
        XCTAssertNil(Entry(draft).tracked)
        var saved = draft
        try await draft.send(to: site, using: tracker, reporter: reporter) { saved = $0 }
        XCTAssertNil(Entry(Report()).reference)
        XCTAssertEqual(Entry(saved).reference, submitted)
        let report = try XCTUnwrap(Entry(saved).tracked)
        XCTAssertEqual(report.tracker.absoluteString, "https://feedback.fulbloom.com/tracker/\(submitted.uuidString.lowercased())")
        let waiting = try await report.needsReply(using: tracker, reporter: reporter)
        XCTAssertTrue(waiting)
        do {
            _ = try await report.needsReply(using: tracker, reporter: String(repeating: "b", count: 64))
            XCTFail("Read a report under another account")
        } catch Issue.account {}
        saved.delivered = false
        XCTAssertNil(Entry(saved).tracked)
        saved.delivered = true
        saved.destination = "https://example.invalid"
        XCTAssertNil(Entry(saved).tracked)
    }
}
