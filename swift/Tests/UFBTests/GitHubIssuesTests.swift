import XCTest
@testable @_spi(Apps) import UFB
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A small GitHub with one repository.
private actor FakeGitHub {
    var requests = [URLRequest]()
    var issues = [[String: Any]]()
    var comments = [[String: Any]]()
    /// Store what arrives, but lose the answer.
    var drops = false

    var issueCount: Int { issues.count }
    var firstBody: String? { issues.first?["body"] as? String }

    func drop(_ value: Bool) { drops = value }
    func say(_ text: String, by login: String) {
        comments.append(["id": comments.count + 1, "html_url": "https://github.com/example/board/issues/1#c", "body": text,
                         "created_at": "2026-12-26T10:00:00Z", "user": ["login": login]])
    }
    func close(as reason: String) { issues[0]["state"] = "closed"; issues[0]["state_reason"] = reason }

    private func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let sent = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var status = 200, body: Any = [String: Any]()
        switch (request.httpMethod, request.url?.path) {
        case ("GET", "/repos/example/board"):
            body = ["id": 42, "private": false, "has_issues": true, "archived": false, "permissions": ["push": true]] as [String: Any]
        case ("GET", "/repos/example/board/issues"): body = issues
        case ("GET", "/repos/example/board/issues/1"): body = issues[0]
        case ("GET", "/repos/example/board/issues/1/comments"): body = comments
        case ("POST", "/repos/example/board/issues"):
            issues.append(["number": 1, "html_url": "https://github.com/example/board/issues/1", "state": "open",
                           "created_at": "2026-12-26T09:00:00Z", "title": sent["title"]!, "body": sent["body"]!])
            (status, body) = (201, issues[0])
        case ("POST", "/repos/example/board/issues/1/comments"):
            say(sent["body"] as! String, by: "Sam")
            (status, body) = (201, comments.last!)
        case ("POST", "/user-attachments/assets"):
            (status, body) = (201, ["url": "https://github.com/user-attachments/assets/\(requests.count)"])
        default: (status, body) = (404, ["message": "Not Found"])
        }
        if drops, request.httpMethod == "POST" { throw URLError(.networkConnectionLost) }
        return (try JSONSerialization.data(withJSONObject: body),
                HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    nonisolated func account(_ person: String = "sam") throws -> GitHubIssues {
        try GitHubIssues(person: person, token: "secret", using: Connection { try await self.answer($0) })
    }
}

final class GitHubIssuesTests: XCTestCase {
    private let picture = GitHubIssues.File(name: "Results [1].png", type: "image/png", bytes: Data("image".utf8))

    func testOpensOneIssueHoweverOftenItIsSent() async throws {
        let server = FakeGitHub(), github = try server.account(), id = UUID()
        let repository = try await github.repository("example/board")
        XCTAssertEqual(repository, .init(name: "example/board", id: 42, isPrivate: false, takesIssues: true, takesFiles: true))
        func open() async throws -> Delivery {
            try await github.open(id, title: "Filters", files: [picture], in: repository) { links in
                "Search loses them.\n\n" + GitHubIssues.markdown("Results [1].png", type: "image/png", at: links["Results [1].png"]!)
            }
        }
        await server.drop(true)
        do { _ = try await open(); XCTFail("No answer") } catch is URLError {}
        // The upload failed, so there is no issue yet. Lose the answer about the issue itself next.
        var count = await server.issueCount
        XCTAssertEqual(count, 0)
        await server.drop(false)
        let first = try await open(), second = try await open()
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.ref, "example/board#1")
        XCTAssertEqual(first.page?.absoluteString, "https://github.com/example/board/issues/1")
        XCTAssertEqual(first.report?.absoluteString, "https://api.github.com/repos/example/board/issues/1")
        count = await server.issueCount
        XCTAssertEqual(count, 1)
        let stored = await server.firstBody
        let body = try XCTUnwrap(stored)
        XCTAssertTrue(body.hasPrefix(#"Search loses them.\#n\#n![Results \[1\].png](https://github.com/user-attachments/assets/"#), body)
        XCTAssertTrue(body.hasSuffix("\n\n<!-- ufb:\(id.uuidString.lowercased()) -->"), body)

        let requests = await server.requests
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer secret" })
        let upload = try XCTUnwrap(requests.last { $0.url?.host == "uploads.github.com" })
        XCTAssertEqual(upload.url?.absoluteString, "https://uploads.github.com/user-attachments/assets" +
            "?content_type=image%2Fpng&name=Results%20%5B1%5D.png&repository_id=42")
        XCTAssertEqual(upload.httpBody, picture.bytes)
    }

    func testFindsAnIssueWhoseAnswerWasLost() async throws {
        let server = FakeGitHub(), github = try server.account(), id = UUID()
        let repository = try await github.repository("example/board")
        await server.drop(true)
        do {
            _ = try await github.open(id, title: "Filters", files: [], in: repository) { _ in "Text" }
            XCTFail("No answer")
        } catch is URLError {}
        await server.drop(false)
        let found = try await github.open(id, title: "Filters", files: [], in: repository) { _ in "Text" }
        XCTAssertEqual(found.ref, "example/board#1")
        let count = await server.issueCount
        XCTAssertEqual(count, 1)
    }

    func testFollowsAndAnswersAnIssue() async throws {
        let server = FakeGitHub(), github = try server.account(), id = UUID()
        let issue = try await github.open(UUID(), title: "Filters", files: [], in: github.repository("example/board")) { _ in "Text" }
        let address = try XCTUnwrap(issue.report)
        XCTAssertTrue(GitHubIssues.owns(address))
        await server.say("Which browser?", by: "alex")
        for _ in 0..<2 { _ = try await github.reply(id, files: [], to: address) { _ in "Safari" } }
        let report = try await github.report(address)
        XCTAssertEqual(report.status, "Open")
        XCTAssertEqual(report.ref, "example/board#1")
        XCTAssertEqual(report.messages?.map(\.text), ["Which browser?", "Safari"])
        XCTAssertEqual(report.messages?.map(\.isFromTeam), [true, false])
        XCTAssertEqual(report.messages?.map(\.author), ["alex", "Sam"])
        XCTAssertEqual(report.messages?.last?.id, id.uuidString.lowercased())
        await server.close(as: "not_planned")
        let closed = try await github.report(address)
        XCTAssertEqual(closed.status, "Closed as not planned")
    }

    func testSaysWhyNot() async throws {
        let github = try FakeGitHub().account()
        do { _ = try await github.repository("example/gone"); XCTFail("Not there") } catch let refusal as RefusedReport {
            XCTAssertEqual(refusal, RefusedReport(status: 404, detail: "Not Found"))
        }
        let closed = GitHubIssues.Repository(name: "example/board", id: 42, isPrivate: false, takesIssues: true, takesFiles: false)
        do {
            _ = try await github.open(UUID(), title: "x", files: [picture], in: closed) { _ in "" }
            XCTFail("Can’t push")
        } catch is InvalidReport {}
        XCTAssertThrowsError(try GitHubIssues(person: "sam", token: "a\nb"))
        for address in ["https://example.org/repos/a/b/issues/1", "https://api.github.com/repos/a/b/issues", "http://127.0.0.1:9/reports/1",
                        "https://api.github.com/repos/a/b/issues/1/comments", "https://api.github.com/repos/a/b/pulls/1"] {
            XCTAssertFalse(GitHubIssues.owns(try XCTUnwrap(URL(string: address))), address)
        }
        XCTAssertTrue(GitHubIssues.accepts("video/mp4", size: 20_000_000))
        XCTAssertFalse(GitHubIssues.accepts("image/png", size: 20_000_000))
        XCTAssertFalse(GitHubIssues.accepts("text/plain", size: 10))
    }
}
