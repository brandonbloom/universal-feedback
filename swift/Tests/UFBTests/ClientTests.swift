import XCTest
import UFB
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private struct UnexpectedTransport: Transport {
    func perform(_ request: URLRequest) async throws -> Data {
        XCTFail("Corrupt bytes should fail before networking")
        throw FeedbackError.invalid
    }
}

final class ClientTests: XCTestCase {
    func testEmpty() { XCTAssertThrowsError(try Manifest()) }
    func testDraft() throws {
        let m = try Manifest(message: "A suggestion")
        XCTAssertEqual(try JSONDecoder().decode(Manifest.self, from: JSONEncoder().encode(m)).ufb, Wire.version)
    }
    func testCorruptUpload() async throws {
        let client = Client(base: URL(string: "https://example.invalid")!, transport: UnexpectedTransport())
        let artifact = Artifact(name: "log", mediaType: "text/plain", data: Data("abc".utf8))
        do {
            try await client.upload(Data("xyz".utf8), artifact: artifact, to: UUID())
            XCTFail("Expected digest mismatch")
        } catch FeedbackError.integrity {}
    }

    func testLive() async throws {
        guard let url = ProcessInfo.processInfo.environment["UFB_TEST_URL"] else { throw XCTSkip("No test server") }
        let endpoint = try XCTUnwrap(URL(string: url))
        guard endpoint.port != 8787 else { throw XCTSkip("Use a disposable receiver") }
        let client = Client(base: endpoint)
        let capabilities = try await client.capabilities()
        XCTAssertEqual(capabilities.ufb, Wire.version)
        XCTAssertTrue(capabilities.features.contains("offset-upload"))
        let a = Artifact(name: "test.txt", mediaType: "text/plain", data: Data("abc".utf8))
        let m = try Manifest(message:"Swift report",app:"Swift",artifacts:[a])
        let r = try await client.submit(m)
        let pending = try await client.privacy(r.id)
        XCTAssertEqual(pending.last?.status, "pending")
        try await client.upload(Data("abc".utf8),artifact:a,to:r.id)
        _ = try await client.append(Note(message:"More context"), to:r.id)
        let downloaded = try await client.download(a, from: r.id)
        XCTAssertEqual(downloaded, Data("abc".utf8))
        let checks = try await client.privacy(r.id)
        XCTAssertEqual(checks.map(\.location), ["manifest", "attachment", "note"])
        XCTAssertEqual(checks.map(\.status), ["screened", "screened", "screened"])
        let disposable = try await client.submit(Manifest(message: "Synthetic excision test"))
        try await client.excise(disposable.id)
        do {
            _ = try await client.read(disposable.id)
            XCTFail("Expected an excised submission")
        } catch FeedbackError.response(410) {}
        let status = try await client.read(r.id)
        XCTAssertEqual(status.notes.count, 1)
        XCTAssertEqual(status.transfers.first?.complete, true)
    }
}
