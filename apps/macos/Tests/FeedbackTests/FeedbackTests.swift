import XCTest
import UFB
@testable import Feedback

final class FeedbackTests: XCTestCase {
    private func sample(_ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("demo.txt")
        try data.write(to: file)
        return file
    }

    @MainActor
    func testConsentAndReset() throws {
        let model = Composer()
        model.suggestion = "Example · org.example · 1"
        model.draft.message = "  A suggestion  "
        model.review()
        let first = try XCTUnwrap(model.report?.manifest)
        XCTAssertNil(first.app)
        XCTAssertEqual(first.message, "A suggestion")
        model.edit()
        model.review()
        XCTAssertEqual(first.id, model.report?.manifest.id)
        model.edit()
        model.draft.app = model.suggestion
        model.review()
        XCTAssertNotEqual(first.id, model.report?.manifest.id)
        XCTAssertEqual(model.report?.manifest.app, model.suggestion)
        model.reset()
        XCTAssertNil(model.draft.app)
        XCTAssertNil(model.suggestion)
        XCTAssertThrowsError(try model.draft.review())
    }

    func testFileOnlySnapshot() throws {
        let original = Data("synthetic".utf8)
        let url = try sample(original)
        var draft = Draft()
        try draft.add([url])
        let report = try draft.review()
        try Data("changed".utf8).write(to: url)
        XCTAssertEqual(report.files[0].bytes, original)
        XCTAssertEqual(report.manifest.artifacts[0].name, "demo.txt")
        XCTAssertNil(report.manifest.message)
        draft.remove(report.files[0].id)
        XCTAssertThrowsError(try draft.review())
        XCTAssertNotEqual(report.manifest.id, draft.id)
        let archive = try report.archive()
        XCTAssertTrue(archive.contains(original))
        XCTAssertFalse(archive.contains(Data(url.path.utf8)))
        XCTAssertTrue(archive.contains(Data("artifacts/\(report.files[0].id.uuidString.lowercased())".utf8)))
    }

    func testLimitsAndAtomicSelection() throws {
        let url = try sample(Data([1]))
        let empty = try sample(Data())
        var draft = Draft()
        XCTAssertThrowsError(try draft.add([url, empty]))
        XCTAssertTrue(draft.files.isEmpty)
        XCTAssertThrowsError(try draft.add(Array(repeating: url, count: 17)))
        draft.message = String(repeating: "a", count: 16385)
        XCTAssertThrowsError(try draft.review())
        for port in ["", "65536", "0", "8@host", "80/path"] { XCTAssertNil(LocalTransport.endpoint(port: port)) }
    }

    func testGoInterop() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["FEEDBACK_TEST_PORT"], let url = LocalTransport.endpoint(port: port),
              Int(port)! >= 49152, let cli = env["FEEDBACK_TEST_CLI"] else {
            throw XCTSkip("Requires disposable Go receiver and verifier")
        }
        let client = Client(base: url, transport: LocalTransport())
        var draft = Draft()
        draft.message = "Sample note"
        try await draft.review().send(using: client) { _ in }
        let file = try sample(Data(repeating: 65, count: (1 << 20) + 5))
        try draft.add([file])
        let report = try draft.review()
        let bundle = file.appendingPathExtension("ufb")
        try report.archive().write(to: bundle)
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: cli)
        verify.arguments = ["verify", bundle.path]
        try verify.run()
        verify.waitUntilExit()
        XCTAssertEqual(verify.terminationStatus, 0)
        let interrupted = Client(base: url, transport: LostUploadResponse())
        do {
            try await report.send(using: interrupted) { XCTAssertEqual($0.id, report.manifest.id) }
            XCTFail("Expected a lost acknowledgement")
        } catch URLError.networkConnectionLost {
            let partial = try await client.read(report.manifest.id)
            XCTAssertEqual(partial.transfers.first?.offset, 1 << 20)
            XCTAssertEqual(partial.transfers.first?.complete, false)
        }
        for _ in 0..<2 {
            try await report.send(using: client) { XCTAssertEqual($0.id, report.manifest.id) }
        }
        let history = try await client.history()
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history.first?.transfers.first?.offset, report.files[0].bytes.count)
    }
}

private struct LostUploadResponse: Transport {
    func perform(_ request: URLRequest) async throws -> Data {
        let response = try await LocalTransport().perform(request)
        if request.httpMethod == "PUT" { throw URLError(.networkConnectionLost) }
        return response
    }
}
