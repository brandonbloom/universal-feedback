import XCTest
import UFB
@testable import UFBApp
@testable @_spi(Apps) import UFBUI

private let site: Site = {
    var site = Site()
    site.send = Site.Destination(url: URL(string: "https://tracker.example.net/feedback")!)
    return site
}()

final class TrackerTests: XCTestCase {
    override func setUp() { useSampleTracker() }
    override func tearDown() { forgetTrackers() }

    func testCredentialBoundToTracker() throws {
        let access = try XCTUnwrap(TrackerAccess(sampleTracker, signIn: sampleSignIn(resource: "https://tracker.example.net/")))
        XCTAssertFalse(access.onDevice)
        XCTAssertNil(TrackerAccess(sampleTracker, signIn: try sampleSignIn(resource: "https://feedback.example.net/")))
        XCTAssertNil(TrackerAccess(sampleTracker, signIn: try sampleSignIn(resource: "https://tracker.example.net/", seconds: -10)))
        for url in ["https://login.example.net/feedback", "https://other.example/feedback",
                    "http://localhost:57704/feedback", "https://tracker.example.net/sync/pending",
                    "https://tracker.example.net:8443/feedback", "https://tracker.example.net",
                    "https://tracker.example.net.example.org/feedback", "http://tracker.example.net/feedback",
                    "https://example.org@tracker.example.net/feedback"] {
            XCTAssertThrowsError(try access.authorized(URLRequest(url: XCTUnwrap(URL(string: url)))), url)
        }
        for path in ["feedback", ".well-known/ufb.json", "reports/1/files/attachments%2Fa.png"] {
            XCTAssertNoThrow(try access.authorized(URLRequest(url: XCTUnwrap(URL(string: "https://tracker.example.net/" + path)))))
        }
    }

    @MainActor func testAuthenticationFailurePreservesRetry() async throws {
        let unauthorized = Connection { try answer($0, [:], status: 302) }
        let report = Report(message: "hello", destination: sampleTracker.origin.absoluteString)
        let reporter = String(repeating: "a", count: 64)
        var checkpoint: Report?
        do {
            try await report.send(to: site, using: unauthorized, reporter: reporter) { checkpoint = $0 }
            XCTFail("Expected sign-in to be required")
        } catch { XCTAssertTrue(Tracker.isLoginFailure(error)) }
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
        XCTAssertTrue(Tracker.isLoginFailure(Issue.signedOut))
        XCTAssertFalse(Tracker.isLoginFailure(URLError(.timedOut)))
    }
}

extension TrackerTests {
    @MainActor func testFollowUpUsesReceiptAndOnlyOriginalHouseholdAccount() async throws {
        var draft = Report(message: "sample", destination: sampleTracker.origin.absoluteString)
        let submitted = UUID()
        draft.submissionID = submitted
        let reporter = String(repeating: "a", count: 64)
        let address = "https://tracker.example.net/reports/\(submitted.uuidString.lowercased())"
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
        XCTAssertEqual(report.tracker, sampleTracker)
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

    func testFindsATrackerBehindALogin() async throws {
        Trackers.use([])
        let origin = URL(string: "https://tracker.example.net")!
        let description: [String: Any] = [
            "visibility": "private", "send": ["url": "https://tracker.example.net/device/feedback"],
            "identity": ["required": true, "resource": "https://tracker.example.net/device/",
                         "device": ["apple-app-attest": ["url": "https://tracker.example.net/device/"]]],
        ]
        func connection(_ device: [String: Any]?) -> Connection {
            Connection { request in
                guard request.url?.path == "/device/.well-known/ufb.json", let device else { return try answer(request, [:], status: 302) }
                return try answer(request, device)
            }
        }
        var other = description
        other["identity"] = ["required": true, "device": ["apple-app-attest": ["url": "https://elsewhere.example/device/"]]]
        for unusable in [nil, other] {
            do { _ = try await Tracker.lookUp(origin, using: connection(unusable)); XCTFail("Found a tracker") } catch is RefusedReport {}
            XCTAssertNil(Trackers.find(origin))
        }
        let site = try await Tracker.lookUp(origin, using: connection(description))
        XCTAssertEqual(site.send?.url.path, "/device/feedback")
        let tracker = try XCTUnwrap(Trackers.find(origin))
        XCTAssertEqual(tracker.visibility, .private)
        XCTAssertEqual(tracker.title, "tracker.example.net")
        UserDefaults.standard.removeObject(forKey: "trackers")
    }

    func testEachTrackerHasItsOwnKey() {
        let other = Tracker(origin: URL(string: "https://other.example")!, visibility: .private)
        XCTAssertNotEqual(other.keyName, sampleTracker.keyName)
        XCTAssertNil(Trackers.find(other.origin))
        Trackers.add(other)
        XCTAssertEqual(Trackers.find(other.origin), other)
        Trackers.add(Tracker(origin: other.origin, visibility: .public, keyName: "new"))
        XCTAssertEqual(Trackers.find(other.origin), other, "A known tracker keeps its key")
        UserDefaults.standard.removeObject(forKey: "trackers")
    }

    @MainActor func testKeepsTheKeyFromOlderVersions() throws {
        let defaults = UserDefaults.standard
        let old = ["householdDeviceKey": "key", "householdDestination": true] as [String: Any]
        for (name, value) in old { defaults.set(value, forKey: name) }
        defer { for name in old.keys + ["trackers"] { defaults.removeObject(forKey: name) } }
        Trackers.use([])
        let library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: library.folder) }
        try library.reload()
        try library.save(Report(message: "Elsewhere", destination: "https://board.example"))
        XCTAssertFalse(Trackers.adopt(from: library))
        var report = Report(message: "Sent before", destination: "https://tracker.example.net")
        report.householdReporter = String(repeating: "a", count: 64)
        try library.save(report)
        XCTAssertTrue(Trackers.adopt(from: library))
        XCTAssertEqual(Trackers.find(sampleTracker.origin)?.keyName, "householdDeviceKey")
        XCTAssertEqual(Report.newDraft().destination, "https://tracker.example.net")
        XCTAssertFalse(Trackers.adopt(from: library))
    }

    func testAnAppWithOneTrackerKnowsNoOther() {
        let only = Tracker(name: "Example", address: URL(string: "https://feedback.example.org")!)
        Trackers.use([sampleTracker], only: only)
        XCTAssertNil(Trackers.find(sampleTracker.origin))
        let draft = Report.newDraft()
        XCTAssertEqual(draft.destination, "https://feedback.example.org")
        XCTAssertEqual(draft.destinationName, "Example")
        XCTAssertEqual(draft.tracker, only)
    }
}
