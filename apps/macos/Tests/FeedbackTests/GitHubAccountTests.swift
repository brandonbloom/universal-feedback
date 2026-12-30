@_spi(Apps) import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

/// Sending to GitHub from this Mac, without the browser.
@MainActor
final class GitHubAccountTests: XCTestCase {
    private func composer(_ server: FakeServer) async -> Composer {
        let model = Composer()
        model.takers[.github] = NoPage()
        model.github = GitHubAccount(connection: server.connection) { .init(person: "sam", token: "secret") }
        model.draft.title = FeedbackTitle(text: "Filters")
        model.draft.message = "Search loses filters. Ask tester@example.invalid"
        model.enterDestination("example/board")
        XCTAssertEqual(model.handover, .github, "Nobody has looked yet")
        await model.prepareIssue()
        return model
    }

    func testSendsAsTheAccountAfterSayingThatItIsPublic() async throws {
        let server = FakeServer(), model = await composer(server)
        var sent: SentFeedback?
        model.didSend = { [weak model] in sent = SentFeedback($0, delivery: $1, email: model?.email, address: model?.external?.url) }
        XCTAssertNil(model.handover)
        XCTAssertTrue(model.canSend)
        XCTAssertEqual(model.sender.text, "sam")
        XCTAssertTrue(model.sender.alwaysKnown)
        await model.sendDraft { XCTFail() }
        XCTAssertEqual(model.sendChecks?.questions, [.site(.public, to: nil), .address])
        var posts = await server.posts
        XCTAssertTrue(posts.isEmpty)
        var closed = false
        await model.sendDraft(confirmed: model.sendChecks) { closed = true }
        XCTAssertTrue(closed)
        posts = await server.posts
        XCTAssertEqual(posts, ["/repos/example/board/issues"])
        let title = await server.lastTitle, body = await server.lastBody
        XCTAssertEqual(title, "Filters")
        XCTAssertEqual(body?.hasPrefix("Search loses filters. Ask tester@example.invalid\n\n<!-- ufb:"), true)
        XCTAssertEqual(sent?.report?.absoluteString, "https://api.github.com/repos/example/board/issues/1")
        XCTAssertEqual(sent?.handedTo?.name, "example/board")
        XCTAssertFalse(model.hasDraft)

        // Someone who trusts the place isn’t asked again.
        let place = try XCTUnwrap(model.choices.destinations.first)
        model.choices.setTrust(true, for: place.id, name: place.name)
        model.draft.message = "Another one. Ask tester@example.invalid"
        model.enterDestination("example/board")
        closed = false
        await model.sendDraft { closed = true }
        XCTAssertTrue(closed, model.status)
    }

    func testCommandsNeverOpenAPage() async throws {
        let server = FakeServer()
        let account = GitHubAccount(connection: server.connection) { .init(person: "sam", token: "secret") }
        let start = ["-to", "example/board", "-subject", "Filters", "-message", "Search loses filters"]
        let quiet = try FeedbackCommand(.send, start), match = try XCTUnwrap(quiet.repository)
        do {
            _ = try await quiet.run(on: match, as: account)
            XCTFail("Sent in public without being told to")
        } catch { XCTAssertTrue(error.localizedDescription.contains("--public"), error.localizedDescription) }
        var posts = await server.posts
        XCTAssertTrue(posts.isEmpty)
        let sent = try await FeedbackCommand(.send, ["--public"] + start).run(on: match, as: account)
        XCTAssertEqual(sent["report"] as? String, "https://api.github.com/repos/example/board/issues/1")
        posts = await server.posts
        XCTAssertEqual(posts, ["/repos/example/board/issues"])
        do {
            _ = try await FeedbackCommand(.send, ["--public"] + start).run(on: match, as: GitHubAccount())
            XCTFail("Sent while signed out")
        } catch { XCTAssertEqual(error.localizedDescription, GitHubAccount.signedOut) }
        XCTAssertThrowsError(try FeedbackCommand(.send, ["--public=no"] + start))
        XCTAssertNil(try FeedbackCommand(.send, ["-to", "57704", "-message", "x"]).repository)
        XCTAssertNil(try FeedbackCommand(.send, ["-to", "https://feedback.example.org/device/", "-message", "x"]).repository)
        XCTAssertEqual(try FeedbackCommand(.read, ["https://api.github.com/repos/example/board/issues/1"]).repository?.name, "example/board")
    }

    func testFilesNeedPushAccess() async throws {
        let server = FakeServer(), model = await composer(server)
        await server.allowPush(false)
        try model.draft.addImage(sampleScreenshot(rows: 2))
        XCTAssertEqual(model.handover, .github, "Not known yet")
        await model.prepareIssue()
        XCTAssertEqual(model.handover, .github)

        let other = FakeServer(), allowed = await composer(other)
        try allowed.draft.addImage(sampleScreenshot(rows: 2))
        await allowed.prepareIssue()
        XCTAssertNil(allowed.handover)
        await allowed.sendDraft { XCTFail() }
        var closed = false
        await allowed.sendDraft(confirmed: allowed.sendChecks) { closed = true }
        XCTAssertTrue(closed, allowed.status)
        let body = await other.lastBody
        XCTAssertEqual(body?.contains("](https://github.com/user-attachments/assets/1)"), true, body ?? "")
        // GitHub has no player or picture for this one.
        allowed.draft.message = "Log"
        allowed.enterDestination("example/board")
        allowed.draft.append([Evidence(name: "log.txt", mediaType: "text/plain", "line")])
        await allowed.prepareIssue()
        XCTAssertEqual(allowed.handover, .github)
    }

    func testMissingRepositoryKeepsTheDraft() async throws {
        let server = FakeServer(), model = await composer(server)
        await server.fail(.missing)
        let problem = "GitHub can’t find example/board, or your account can’t use it."
        await model.sendDraft { XCTFail() }
        XCTAssertEqual(model.status, problem)
        try model.draft.addImage(sampleScreenshot(rows: 2))
        model.enterDestination("example/missing")
        await model.prepareIssue()
        model.didSend = { _, _ in XCTFail() }
        await model.handOver { XCTFail() }
        XCTAssertEqual(model.status, "GitHub can’t find example/missing, or your account can’t use it.")
        XCTAssertTrue(model.hasDraft)
        XCTAssertFalse(model.busy)
    }

    func testBrowserIsStillThere() async {
        let model = await composer(FakeServer())
        model.usesBrowser = true
        XCTAssertEqual(model.handover, .github)
        model.enterDestination("example/other")
        XCTAssertFalse(model.usesBrowser)
        XCTAssertNil(model.handover)
        model.github = GitHubAccount()
        XCTAssertEqual(model.handover, .github)
        XCTAssertEqual(model.sender.text, "Your GitHub account")
        model.markSecurity(true)
        XCTAssertNil(model.issueMatch)
        XCTAssertNil(model.handover)
    }

    func testRefusalKeepsTheDraftEditable() async {
        let server = FakeServer(), model = await composer(server)
        // GitHub shows who wrote an issue.
        model.draft.from = Sender.anonymous
        await model.sendDraft { XCTFail() }
        XCTAssertEqual(model.status, Sender.brokenPromiseNote)
        XCTAssertNil(model.sendChecks)
        model.draft.from = nil
        await model.sendDraft { XCTFail() }
        await server.fail(.refuse)
        await model.sendDraft(confirmed: model.sendChecks) { XCTFail() }
        XCTAssertEqual(model.status, "GitHub refused this: Interactions are limited.")
        XCTAssertNil(model.report)
        XCTAssertNil(model.destination)
        XCTAssertTrue(model.hasDraft)
    }

    func testRetryAfterARestartFindsTheFirstIssue() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let server = FakeServer(), model = await composer(server)
        await model.restoreDrafts(from: DraftStore(directory: directory))
        model.draft.message += "."
        await model.sendDraft { XCTFail() }
        await server.fail(.loseAnswer)
        await model.sendDraft(confirmed: model.sendChecks) { XCTFail() }
        XCTAssertEqual(model.status, "Delivery unconfirmed.")
        XCTAssertNotNil(model.destination)

        await server.fail(nil)
        let restarted = Composer()
        restarted.github = model.github
        await restarted.restoreDrafts(from: DraftStore(directory: directory))
        XCTAssertNotNil(restarted.report)
        XCTAssertEqual(restarted.issueMatch?.name, "example/board")
        XCTAssertNil(restarted.receiver)
        var reference: String?, closed = false
        restarted.didSend = { reference = $1?.ref }
        await restarted.sendDraft { closed = true }
        XCTAssertTrue(closed, restarted.status)
        XCTAssertEqual(reference, "example/board#1")
        let posts = await server.posts
        XCTAssertEqual(posts, ["/repos/example/board/issues"])
    }

    func testAnswersInTheIssue() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let server = FakeServer(), model = Composer()
        model.github = GitHubAccount(connection: server.connection) { .init(person: "sam", token: "secret") }
        let address = try XCTUnwrap(URL(string: "https://api.github.com/repos/example/board/issues/1"))
        XCTAssertTrue(model.follows(address))
        let question = Question(report: UUID(), address: address, title: "Filters", text: "")
        let opened = await model.openAnswer(to: question, in: DraftStore(directory: directory))
        XCTAssertTrue(opened)
        XCTAssertNil(model.receiver)
        model.draft.message = "Safari"
        await model.sendDraft { XCTFail() }
        XCTAssertEqual(model.sendChecks?.questions, [.site(.public, to: nil)])
        var closed = false
        await model.sendDraft(confirmed: model.sendChecks) { closed = true }
        XCTAssertTrue(closed, model.status)
        let posts = await server.posts
        XCTAssertEqual(posts, ["/repos/example/board/issues/1/comments"])
    }

    func testAsksTheTool() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let tool = home.appendingPathComponent("gh")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "#!/bin/sh\n[ \"$1\" = fail ] && exit 1\n[ \"$1\" = wait ] && exec sleep 30\necho \"$@\"\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        XCTAssertEqual(GitHubTool.find(home: home, path: "bin:\(home.path)")?.path, tool.path)
        let answer = await GitHubTool.run(tool, ["auth", "token"])
        XCTAssertEqual(answer, "auth token")
        let failed = await GitHubTool.run(tool, ["fail"]), slow = await GitHubTool.run(tool, ["wait"], limit: 0.2)
        XCTAssertNil(failed)
        XCTAssertNil(slow)
        let missing = await GitHubTool.run(home.appendingPathComponent("none"), [])
        XCTAssertNil(missing)
    }
}

private struct NoPage: Taker {
    func questions(about message: EmailMessage) -> [SendQuestion] { [] }
    func open(_ message: EmailMessage) async throws { XCTFail("The browser stays closed") }
}

/// One public repository.
private actor FakeServer {
    enum Failure { case refuse, loseAnswer, missing }
    private(set) var posts = [String]()
    private var issues = [[String: Any]]()
    private var failure: Failure?
    private var push = true
    private(set) var lastTitle, lastBody: String?

    func fail(_ failure: Failure?) { self.failure = failure }
    func allowPush(_ value: Bool) { push = value }

    private func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        let path = request.url!.path
        var status = 200, body: Any = [String: Any]()
        if failure == .missing {
            (status, body) = (404, ["message": "Not Found"])
        } else if request.httpMethod == "POST" {
            status = 201
            if path == "/user-attachments/assets" {
                body = ["url": "https://github.com/user-attachments/assets/1"]
            } else if failure == .refuse {
                (status, body) = (403, ["message": "Interactions are limited."])
            } else {
                posts.append(path)
                let sent = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
                (lastTitle, lastBody) = (sent["title"], sent["body"])
                let issue: [String: Any] = ["id": 1, "number": 1, "html_url": "https://github.com/example/board/issues/1", "state": "open",
                                            "created_at": "2026-12-26T09:00:00Z", "title": sent["title"] ?? "", "body": sent["body"]!]
                if path.hasSuffix("/issues") { issues.append(issue) }
                body = issue
                if failure == .loseAnswer { throw URLError(.networkConnectionLost) }
            }
        } else if path.hasSuffix("/issues") { body = issues
        } else if path.hasSuffix("/comments") { body = [Any]()
        } else { body = ["id": 42, "private": false, "has_issues": true, "permissions": ["push": push]] as [String: Any] }
        return (try JSONSerialization.data(withJSONObject: body),
                HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    nonisolated var connection: Connection { Connection { try await self.answer($0) } }
}
