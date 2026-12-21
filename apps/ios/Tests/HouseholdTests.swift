import XCTest
import UFB
@testable import Feedback

final class HouseholdTests: XCTestCase {
    private func cookie(domain: String = "feedback.fulbloom.com", secure: Bool = true,
                        name: String = "CF_Authorization", expires: Date = Date().addingTimeInterval(900)) throws -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: "synthetic.test.cookie", .domain: domain, .path: "/", .expires: expires
        ]
        if secure { properties[.secure] = "TRUE" }
        return try XCTUnwrap(HTTPCookie(properties: properties))
    }

    func testLoginOrigins() {
        XCTAssertTrue(Household.allowsNavigation(Household.login))
        XCTAssertTrue(Household.allowsNavigation(URL(string: "https://fulbloom.cloudflareaccess.com/cdn-cgi/access/login")))
        for input in ["https://other.cloudflareaccess.com", "https://feedback.fulbloom.com.example.org",
                      "https://feedback.fulbloom.com:444", "http://feedback.fulbloom.com",
                      "https://example.org@feedback.fulbloom.com", "https://feedback.fulbloom.com@example.org",
                      "https://example.org", "https://fulbloom.cloudflareaccess.com.evil.org", "file:///tmp/a"] {
            XCTAssertFalse(Household.allowsNavigation(URL(string: input)), input)
        }
    }

    func testLoginCookieScope() throws {
        XCTAssertNil(HouseholdTransport(cookie: try cookie(domain: ".fulbloom.com")))
        XCTAssertNil(HouseholdTransport(cookie: try cookie(domain: "fulbloom.cloudflareaccess.com")))
        XCTAssertNil(HouseholdTransport(cookie: try cookie(secure: false)))
        XCTAssertNil(HouseholdTransport(cookie: try cookie(name: "session")))
        XCTAssertNil(HouseholdTransport(cookie: try cookie(expires: Date().addingTimeInterval(-10))))
    }

    func testCredentialBoundToRelay() throws {
        let transport = try XCTUnwrap(HouseholdTransport(cookie: cookie()))
        let original = URLRequest(url: Household.login)
        let authorized = try transport.authorized(original)
        XCTAssertEqual(authorized.value(forHTTPHeaderField: "Cookie"), "CF_Authorization=synthetic.test.cookie")
        XCTAssertNil(original.value(forHTTPHeaderField: "Cookie"))
        for url in ["https://fulbloom.cloudflareaccess.com/ufb", "https://other.example/ufb",
                    "http://localhost:57704/ufb", "https://feedback.fulbloom.com/sync/pending",
                    "https://feedback.fulbloom.com:8443/ufb"] {
            XCTAssertThrowsError(try transport.authorized(URLRequest(url: XCTUnwrap(URL(string: url)))))
        }
        XCTAssertThrowsError(try transport.authorized(URLRequest(url: Household.origin)))
    }

    @MainActor func testAuthenticationFailurePreservesRetry() async throws {
        struct Unauthorized: Transport {
            func perform(_ request: URLRequest) async throws -> Data {
                throw FeedbackError.response(401)
            }
        }
        let report = Report(message: "hello", destination: Household.origin.absoluteString)
        let reporter = String(repeating: "a", count: 64)
        var checkpoint: Report?
        do {
            try await report.send(transport: Unauthorized(), reporter: reporter, checkpoint: { checkpoint = $0 }, progress: { _, _ in })
            XCTFail("Expected sign-in to be required")
        } catch FeedbackError.response(let status) {
            XCTAssertTrue(Household.isLoginFailure(status))
        }
        let frozen = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(XCTUnwrap(checkpoint)))
        XCTAssertEqual(frozen.householdReporter, reporter)
        let payload = try JSONEncoder().encode(XCTUnwrap(frozen.frozen))
        XCTAssertNil(payload.range(of: Data(reporter.utf8)))
        for wrong in [nil, "malformed", String(repeating: "b", count: 64)] {
            do {
                try await frozen.send(transport: Unauthorized(), reporter: wrong,
                                      checkpoint: { _ in XCTFail("Changed frozen report") }, progress: { _, _ in })
                XCTFail("Retry under another account")
            } catch Issue.account {}
        }
        XCTAssertEqual(checkpoint?.frozen?.id, report.id)
        XCTAssertEqual(checkpoint?.destination, report.destination)
        XCTAssertFalse(try XCTUnwrap(checkpoint).delivered)
        XCTAssertTrue(Household.isLoginFailure(302))
        XCTAssertTrue(Household.isLoginFailure(403))
        XCTAssertFalse(Household.isLoginFailure(500))
    }
}

extension HouseholdTests {
    @MainActor func testFollowUpUsesReceiptAndOnlyOriginalHouseholdAccount() async throws {
        struct Tracker: Transport {
            let id: UUID
            var returnedID: UUID?
            func perform(_ request: URLRequest) async throws -> Data {
                let path = request.httpMethod == "POST" ? "" : "/\(id.uuidString.lowercased())/status"
                XCTAssertEqual(request.url?.absoluteString, "https://feedback.fulbloom.com/ufb/submissions" + path)
                return try JSONSerialization.data(withJSONObject: [
                    "id": (returnedID ?? id).uuidString, "received": "2026-12-20T12:00:00Z", "outstanding": 2
                ])
            }
        }
        var draft = Report(message: "sample", destination: Household.origin.absoluteString)
        let submitted = UUID()
        draft.submissionID = submitted
        let reporter = String(repeating: "a", count: 64)
        let tracker = Tracker(id: submitted)
        XCTAssertNil(Entry(draft).tracked)
        var saved = draft
        try await draft.send(transport: tracker, reporter: reporter, checkpoint: { saved = $0 }, progress: { _, _ in })
        XCTAssertNil(Entry(Report()).reference)
        XCTAssertEqual(Entry(saved).reference, submitted)
        let report = try XCTUnwrap(Entry(saved).tracked)
        XCTAssertEqual(report.tracker.absoluteString, "https://feedback.fulbloom.com/tracker/\(submitted.uuidString.lowercased())")
        let count = try await report.outstanding(using: tracker, reporter: reporter)
        XCTAssertEqual(count, 2)
        do {
            _ = try await report.outstanding(using: tracker, reporter: String(repeating: "b", count: 64))
            XCTFail("Read a report under another account")
        } catch Issue.account {}
        do {
            _ = try await report.outstanding(using: Tracker(id: submitted, returnedID: UUID()), reporter: reporter)
            XCTFail("Accepted another report's badge")
        } catch FeedbackError.invalid {}
        saved.delivered = false
        XCTAssertNil(Entry(saved).tracked)
        saved.delivered = true
        saved.destination = "https://example.invalid"
        XCTAssertNil(Entry(saved).tracked)
    }
}
