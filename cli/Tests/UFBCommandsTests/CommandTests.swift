import ArgumentParser
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import UFB
import XCTest
@testable import UFBCommands

/// Answers like a tracker, and like GitHub.
private actor FakeServer {
    private(set) var requests = [URLRequest]()
    var isPrivate = false

    func hide() { isPrivate = true }
    var posts: [URLRequest] { requests.filter { $0.httpMethod == "POST" } }

    nonisolated var connection: Connection { Connection { try await self.answer($0) } }

    private func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let url = request.url!, path = url.path, post = request.httpMethod == "POST"
        let base = "\(url.scheme!)://\(url.host!)" + (url.port.map { ":\($0)" } ?? "")
        let device = path.hasPrefix("/device/") ? "/device" : ""
        let text: String
        switch path {
        case _ where path.hasSuffix("/.well-known/ufb.json"):
            text = #"{"name":"Example","visibility":"private","send":{"url":"\#(base)\#(device)/feedback","maxBytes":10000000},"tracker":{"reports":"\#(base)\#(device)/reports"}}"#
        case "/repos/example/board":
            text = #"{"id":7,"private":\#(isPrivate),"has_issues":true,"permissions":{"push":true}}"#
        case "/repos/example/board/issues" where !post: text = "[]"
        case "/repos/example/board/issues":
            text = #"{"number":1,"html_url":"https://github.com/example/board/issues/1","state":"open","created_at":"2026-01-01T00:00:00Z","title":"Filters"}"#
        case _ where path.hasSuffix("/feedback"): text = #"{"ref":"Example #1","report":"\#(base)\#(device)/reports/1"}"#
        case _ where path.hasSuffix("/reports"): text = #"{"reports":[{"report":"\#(base)/reports/1","received":"2026-01-01T00:00:00Z","status":"Received"}]}"#
        case _ where path.hasSuffix("/reports/1"): text = #"{"report":"\#(base)/reports/1","received":"2026-01-01T00:00:00Z","status":"Received"}"#
        default: throw URLError(.badURL)
        }
        return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

final class CommandTests: XCTestCase {
    private let server = FakeServer()
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func run(_ arguments: String..., preset: String? = nil, signedIn: Bool = true, proves: Bool = false) async throws {
        let plain = server.connection
        let host = CommandHost(via: "test", preset: preset, connection: plain,
                        account: { signedIn ? .init(person: "sam", token: "secret") : nil }) { _ in
            guard proves else { return nil }
            return Connection { request in
                var request = request
                request.setValue("Bearer proof", forHTTPHeaderField: "Authorization")
                return try await plain.perform(request)
            }
        }
        try await UFBCommand.perform(arguments, as: host)
    }

    private func file(_ name: String, _ text: String) throws -> String {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    private func message(of error: Error) -> String { UFBCommand.message(for: error) }

    func testSendingAgainSendsTheSame() async throws {
        let notes = try file("notes.txt", "Sample"), id = "11111111-2222-4333-8444-555555555555"
        for _ in 1...2 {
            try await run("send", notes, "--to", "8788", "--id=" + id, "--message", "Empty list", "--subject", "a=b, c", "--field", "plan=x=y, z")
        }
        let posts = await server.posts
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts[0].httpBody, posts[1].httpBody)
        XCTAssertEqual(posts[0].url?.absoluteString, "http://127.0.0.1:8788/feedback")
        XCTAssertEqual(posts[0].value(forHTTPHeaderField: "Content-Type"), "application/zip")
        let body = String(decoding: posts[0].httpBody ?? Data(), as: UTF8.self)
        for part in ["id: \"\(id)\"", "subject: \"a=b, c\"", "plan: \"x=y, z\"", "via: \"test\"", "attachments/notes.txt"] {
            XCTAssertTrue(body.contains(part), part)
        }
    }

    func testFollowingAReport() async throws {
        try await run("reports", preset: "feedback.example.org")
        try await run("read", "https://feedback.example.org/reports/1")
        try await run("reply", "https://feedback.example.org/reports/1", "--message", "Still empty")
        try await run("remove", "https://feedback.example.org/reports/1")
        let last = await server.requests.suffix(3)
        XCTAssertEqual(last.map(\.httpMethod), ["GET", "POST", "DELETE"])
        XCTAssertEqual(Set(last.map { $0.url?.path }), ["/reports/1"])
    }

    func testProofGoesOnlyToItsTracker() async throws {
        let tracker = "https://feedback.example.org/device/"
        try await run("send", "--message", "x", preset: tracker, proves: true)
        try await run("read", tracker + "reports/1", preset: tracker, proves: true)
        var proofs = await server.requests.map { $0.value(forHTTPHeaderField: "Authorization") }
        XCTAssertEqual(Set(proofs), ["Bearer proof"])
        try await run("read", "https://feedback.example.org/reports/1", preset: tracker, proves: true)
        try await run("read", "https://example.com/device/reports/1", preset: tracker, proves: true)
        try await run("send", "--to", "8788", "--message", "x", preset: tracker, proves: true)
        proofs = await server.requests.dropFirst(proofs.count).map { $0.value(forHTTPHeaderField: "Authorization") }
        XCTAssertEqual(Set(proofs), [nil])
    }

    func testOnlyTheAppProvesItself() async throws {
        let tracker = "https://feedback.example.org/device/"
        for arguments in [["send", "--message", "x"], ["reports"], ["read", tracker + "reports/1"]] {
            do {
                try await UFBCommand.perform(arguments, as: CommandHost(via: "test", preset: tracker, connection: server.connection))
                XCTFail("\(arguments) went without proof")
            } catch { XCTAssertTrue(error is NeedsApp, "\(error)") }
        }
        let requests = await server.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testIssues() async throws {
        do {
            try await run("send", "--to", "example/board", "--message", "Search loses filters")
            XCTFail("Sent in public without being told to")
        } catch { XCTAssertTrue(message(of: error).contains("--public"), message(of: error)) }
        do {
            try await run("send", "--public", "--to", "example/board", "--message", "x", signedIn: false)
            XCTFail("Sent while signed out")
        } catch { XCTAssertEqual(message(of: error), GitHubTool.signedOut) }
        do {
            try await run("send", "--public", "--to", "example/board", "--message", "x", file("log.txt", "line"))
            XCTFail("GitHub has no picture for this file")
        } catch { XCTAssertTrue(message(of: error).contains("files"), message(of: error)) }
        var posts = await server.posts
        XCTAssertTrue(posts.isEmpty)
        await server.hide()
        try await run("send", "--to", "example/board", "--message", "Search loses filters", "--app", "Board", "--version", "2")
        posts = await server.posts
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: posts[0].httpBody ?? Data()) as? [String: String])
        XCTAssertEqual(sent["title"], "Search loses filters")
        XCTAssertEqual(sent["body"]?.hasPrefix("Search loses filters\n\nApp: Board\nVersion: 2\n\n<!-- ufb:"), true, sent["body"] ?? "")
    }

    func testPackThenSend() async throws {
        let report = folder.appendingPathComponent("report.ufb").path
        try await run("pack", report, "--message", "Empty list", "--system")
        let packed = try Data(contentsOf: URL(fileURLWithPath: report))
        try await run("send", report, "--to", "8788")
        let posts = await server.posts
        XCTAssertEqual(posts.last?.httpBody, packed)
        do {
            try await run("pack", report, "--message", "Another")
            XCTFail("Replaced a file")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: report)), packed)
        do {
            try await run("send", file("notes.txt", "Sample"), "--to", "8788")
            XCTFail("Sent a file that isn’t a report")
        } catch { XCTAssertTrue(message(of: error).contains("--message"), message(of: error)) }
    }

    func testDumpsNeedReview() async throws {
        let dump = folder.appendingPathComponent("dump.ufb")
        try Report(message: "x", files: ["data/go-core.bin": Data([0, 1])]).archive().write(to: dump)
        do {
            try await run("send", dump.path, "--to", "8788")
            XCTFail("Sent a dump that nobody reviewed")
        } catch {}
        var posts = await server.posts
        XCTAssertTrue(posts.isEmpty)
        try await run("send", dump.path, "--to", "8788", "--reviewed-dumps")
        posts = await server.posts
        XCTAssertEqual(posts.count, 1)
    }

    func testArguments() async throws {
        for arguments in [["send"], ["send", "--message"], ["send", "--nonsense", "x"], ["send", "--version", "1", "--message", "x"],
                          ["send", "a.ufb", "--subject", "x"], ["send", "--message", "x", "--field", "id=1"], ["read"],
                          ["reply", "https://example.org/reports/1"], ["reports", "x"]] {
            XCTAssertThrowsError(try UFBCommand.parseAsRoot(arguments), "\(arguments)")
        }
        do {
            try await run("send", "--message", "x")
            XCTFail("Went nowhere")
        } catch { XCTAssertTrue(message(of: error).contains("--to"), message(of: error)) }
        XCTAssertTrue(UFBCommand.accepts(["send", "--message", "x"]))
        XCTAssertTrue(UFBCommand.accepts(["--help"]))
        XCTAssertFalse(UFBCommand.accepts([]))
        XCTAssertFalse(UFBCommand.accepts(["-UFBTracker", "https://feedback.example.org/device/"]))
    }

    #if os(macOS)
    func testInstalledPlace() throws {
        let job = folder.appendingPathComponent("job.plist")
        try PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": ["Feedback", "-UFBTracker", "https://feedback.example.org/device/"]],
                                           format: .xml, options: 0).write(to: job)
        XCTAssertEqual(CommandHost.installedPlace(job), "https://feedback.example.org/device/")
    }
    #endif
}
