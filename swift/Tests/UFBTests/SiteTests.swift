import XCTest
@testable import UFB
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers in order and remembers the requests.
private actor Script {
    var answers: [(Int, String)]
    var requests = [URLRequest]()
    init(_ answers: [(Int, String)]) { self.answers = answers }

    func answer(_ request: URLRequest) -> (Data, HTTPURLResponse) {
        requests.append(request)
        let (status, body) = answers.removeFirst()
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                                 headerFields: nil)!)
    }

    nonisolated var connection: Connection { Connection { await self.answer($0) } }
}

final class SiteTests: XCTestCase {
    let send = URL(string: "https://example.org/feedback")!

    func site(_ json: String, from base: String = "https://example.org") throws -> Site {
        try Site(description: Data(json.utf8), from: XCTUnwrap(URL(string: base)))
    }

    func testFind() async throws {
        let script = Script([(200, """
            {"name": " Cork\\u202eboard ", "visibility": "public", "privacy": "/privacy", "form": [],
             "send": {"url": "/feedback", "maxBytes": 5, "later": true},
             "tracker": {"page": "/mine", "reports": "https://10.0.0.1/"}}
            """)])
        let site = try await Site.find(" example.org/board?private=yes ", using: script.connection)
        let requests = await script.requests
        XCTAssertEqual(requests.map(\.url?.absoluteString), ["https://example.org/.well-known/ufb.json"])
        XCTAssertEqual(site.name, "Cork board")
        XCTAssertEqual(site.visibility, .public)
        XCTAssertEqual(site.privacy?.absoluteString, "https://example.org/privacy")
        XCTAssertEqual(site.send, .init(url: send, maxBytes: 5, later: true))
        XCTAssertEqual(site.trackerPage?.absoluteString, "https://example.org/mine")
        XCTAssertNil(site.reports)
    }

    func testAddresses() async throws {
        XCTAssertEqual(try site(#"{"email": "sam@example.org", "visibility": "friends"}"#).email, "sam@example.org")
        XCTAssertThrowsError(try site("{}"))
        XCTAssertThrowsError(try site("[]"))
        for address in ["http://example.org/", "https://127.0.0.1/", "https://192.168.1.4/", "https://printer.local/",
                        "https://[::1]/", "https://[fd00::1]/", "https://2130706433/", "https://sam@example.org/",
                        "javascript:alert(1)"] {
            XCTAssertThrowsError(try site(#"{"send": {"url": "\#(address)"}}"#), address)
        }
        XCTAssertNoThrow(try site(#"{"send": {"url": "http://localhost:8080/x"}}"#, from: "http://127.0.0.1:9000"))
        for page in ["http://example.org", "https://a:b@example.org", "file:///etc", ""] {
            do {
                _ = try await Site.find(page, using: Script([]).connection)
                XCTFail(page)
            } catch is InvalidReport {}
        }
    }

    func testSecurityText() throws {
        struct Case: Decodable {
            struct Contact: Decodable {
                let email, page, phone, policy, encryption: String?
                let expired: Bool?
            }
            let name, text: String
            let contact: Contact?
        }
        let root = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../spec/examples/security.json")
        for example in try JSONDecoder().decode([Case].self, from: Data(contentsOf: root.standardized)) {
            let contact = SecurityContact(file: example.text)
            let way: SecurityContact.Way? = example.contact.flatMap { expected in
                expected.email.map { .email($0) } ?? expected.phone.map { .phone($0) }
                    ?? expected.page.flatMap(URL.init).map { .page($0) }
            }
            XCTAssertEqual(contact?.way, way, example.name)
            XCTAssertEqual(contact?.policy?.absoluteString, example.contact?.policy, example.name)
            XCTAssertEqual(contact?.encryption?.absoluteString, example.contact?.encryption, example.name)
            XCTAssertEqual(contact?.expired ?? false, example.contact?.expired ?? false, example.name)
        }
    }

    func testSecurityContact() async throws {
        let described = try site(#"{"email": "sam@example.org", "security": "https://example.org/report"}"#)
        XCTAssertEqual(described.security?.way, .page(URL(string: "https://example.org/report")!))
        XCTAssertNil(try site(#"{"email": "sam@example.org", "security": "http://example.org"}"#).security)

        let listed = Script([(200, "Contact: mailto:security@example.org")])
        let first = try await SecurityContact.find("example.org/board", site: described, using: listed.connection)
        XCTAssertEqual(first?.way, .email("security@example.org"))
        XCTAssertEqual(first?.source, .securityText)
        let requests = await listed.requests
        XCTAssertEqual(requests.map(\.url?.absoluteString), ["https://example.org/.well-known/security.txt"])

        for answer in [(404, ""), (302, "Contact: mailto:other@example.org"), (200, "Contact: tel:+1-201-555-0123")] {
            let contact = try await SecurityContact.find("example.org", site: described, using: Script([answer]).connection)
            XCTAssertEqual(contact, described.security)
        }
        let phone = try await SecurityContact.find("example.org", using: Script([(200, "Contact: tel:+1-201-555-0123")]).connection)
        XCTAssertEqual(phone?.way, .phone("+1-201-555-0123"))
        let missing = try await SecurityContact.find("example.org", using: Script([(404, "")]).connection)
        XCTAssertNil(missing)

        // GitHub has its own page, so nothing is fetched.
        let repository = try await SecurityContact.find("github.com/example/board.git", using: Script([]).connection)
        XCTAssertEqual(repository?.way, .page(URL(string: "https://github.com/example/board/security")!))
    }

    func testSend() async throws {
        let script = Script([(202, "Thanks!")])
        let result = try await script.connection.send(Report(message: "Hi"), to: .init(url: send))
        XCTAssertEqual(result, Delivery(ref: nil, page: nil, report: nil, missing: []))
        let requests = await script.requests
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Content-Type"), "text/markdown")
        XCTAssertEqual(requests[0].httpMethod, "POST")
    }

    func testRefused() async throws {
        let script = Script([(413, #"{"detail": "Too big"}"#)])
        do {
            _ = try await script.connection.send(Report(message: "Hi"), to: .init(url: send))
            XCTFail("Expected a refusal")
        } catch let error as RefusedReport {
            XCTAssertEqual(error, RefusedReport(status: 413, detail: "Too big"))
        }
    }

    func testLateFiles() async throws {
        let report = try Report(message: "Hi", files: ["attachments/a": Data(repeating: 7, count: 2000)])
        let script = Script([(201, """
            {"ref": "#4", "page": "https://10.0.0.1/", "uploads": {"attachments/a": "/up/1", "attachments/b": "/up/2"}}
            """), (204, "")])
        let stored = expectation(description: "stored")
        let result = try await script.connection.send(report, to: .init(url: send, maxBytes: 1000, later: true)) {
            XCTAssertEqual($0.missing, ["attachments/a", "attachments/b"])
            stored.fulfill()
        }
        await fulfillment(of: [stored], timeout: 1)
        XCTAssertEqual(result, Delivery(ref: "#4", page: nil, report: nil, missing: ["attachments/b"]))
        let requests = await script.requests
        XCTAssertEqual(requests.map(\.url?.path), ["/feedback", "/up/1"])
        XCTAssertEqual(requests[1].httpBody?.count, 2000)

        // Without permission to follow, nothing is sent.
        let unused = Script([])
        do {
            _ = try await unused.connection.send(report, to: .init(url: send, maxBytes: 1000))
            XCTFail("Expected a size limit")
        } catch is InvalidReport {}
    }

    func testTrackedReportCanHaveItsOwnVisibility() throws {
        func visibility(_ more: String) throws -> Site.Visibility? {
            let json = #"{"report": "https://example.org/reports/1", "received": "2026-12-21T19:04:12Z""# + more + "}"
            return try JSONDecoder().decode(TrackedReport.self, from: Data(json.utf8)).visibility
        }
        XCTAssertEqual(try visibility(#", "visibility": "public""#), .public)
        XCTAssertNil(try visibility(#", "visibility": "friends""#))
        XCTAssertNil(try visibility(""))
    }

    /// Run with UFB_TEST_SINK set to the origin of a disposable `ufb-server sink --tracker`.
    func testLiveSink() async throws {
        guard let origin = ProcessInfo.processInfo.environment["UFB_TEST_SINK"] else { throw XCTSkip("No sink") }
        let site = try await Site.find(origin)
        var destination = try XCTUnwrap(site.send)
        destination.maxBytes = 1000
        let report = try Report(message: "Swift report", fields: ["app": "Swift"],
                                files: ["attachments/a.bin": Data(repeating: 7, count: 100_000)])
        let sent = try await Connection.direct.send(report, to: destination)
        XCTAssertEqual(sent.missing, [])
        let again = try await Connection.direct.send(report, to: destination)
        XCTAssertEqual(again.ref, sent.ref)

        let address = try XCTUnwrap(sent.report)
        _ = try await Connection.direct.reply(Report(message: "More"), to: address)
        let tracked = try await Connection.direct.report(address)
        XCTAssertEqual(tracked.id, report.id.uuidString.lowercased())
        XCTAssertEqual(tracked.missing ?? [], [])
        XCTAssertEqual(tracked.messages?.last?.text, "More")
        let page = try await Connection.direct.reports(XCTUnwrap(site.reports))
        XCTAssertTrue(page.reports.contains { $0.id == tracked.id })
        try await Connection.direct.remove(address)
        do {
            _ = try await Connection.direct.send(report, to: destination)
            XCTFail("Expected a removed report")
        } catch let error as RefusedReport {
            XCTAssertEqual(error.status, 410)
        }
    }
}
