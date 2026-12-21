import XCTest
import UFB

final class ClientTests: XCTestCase {
    func testEmpty() { XCTAssertThrowsError(try Manifest()) }
    func testDraft() throws {
        let m = try Manifest(message: "A suggestion")
        XCTAssertEqual(try JSONDecoder().decode(Manifest.self, from: JSONEncoder().encode(m)).ufb, Wire.version)
    }
    func testLive() async throws {
        guard let url = ProcessInfo.processInfo.environment["UFB_TEST_URL"] else { throw XCTSkip("No test server") }
        let client = Client(base: URL(string:url)!)
        let capabilities = try await client.capabilities()
        XCTAssertEqual(capabilities.ufb, Wire.version)
        XCTAssertTrue(capabilities.features.contains("offset-upload"))
        #if canImport(CryptoKit)
        let a = Artifact(name: "test.txt", mediaType: "text/plain", data: Data("abc".utf8))
        #else
        let a = Artifact(name:"test.txt",mediaType:"text/plain",size:3,
                         sha256:"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #endif
        let m = try Manifest(message:"Swift report",app:"Swift",artifacts:[a])
        let r = try await client.submit(m)
        try await client.upload(Data("abc".utf8),artifact:a,to:r.id)
        _ = try await client.append(Note(message:"More context"), to:r.id)
        let status = try await client.read(r.id)
        XCTAssertEqual(status.notes.count, 1)
        XCTAssertEqual(status.transfers.first?.complete, true)
    }
}
