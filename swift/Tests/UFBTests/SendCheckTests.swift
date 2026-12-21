import XCTest
@testable import UFB

final class SendCheckTests: XCTestCase {
    private let rule = ["id": "proof", "ifMissing": "file", "message": "Attach evidence?"]

    private func descriptor(_ entries: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["$schema": SendCheck.schema, "sendChecks": entries])
    }

    func testMalformedAndDuplicateEntries() throws {
        let valid = rule.merging(["whenContains": ".*"]) { $1 }
        let entries: [Any] = [false, 7, [:], rule.merging(["extra": "key"]) { $1 },
                              rule.merging(["ifMissing": "audio"]) { $1 },
                              ["whenContains": NSNull(), "id": "proof", "ifMissing": "file", "message": "x"],
                              valid, rule]
        let rules = try SendCheck.parseDescriptor(descriptor(entries))
        XCTAssertEqual(rules, [SendCheck(id: "proof", ifMissing: .file, message: "Attach evidence?", whenContains: ".*")!])
        XCTAssertEqual(try SendCheck.parseDescriptor(descriptor(rule)), [])
        XCTAssertEqual(try SendCheck.parseDescriptor(descriptor(Array(repeating: rule, count: 17))), [])
        XCTAssertThrowsError(try SendCheck.parseDescriptor(Data(#"{"$schema":"wrong"}"#.utf8)))
        var bytes = try descriptor(Array(repeating: rule, count: 16))
        bytes.append(Data(repeating: 32, count: 32768 - bytes.count))
        XCTAssertEqual(try SendCheck.parseDescriptor(bytes).count, 1)
        bytes.append(32)
        XCTAssertThrowsError(try SendCheck.parseDescriptor(bytes))
    }

    func testSyntax() {
        let id = "a0-" + String(repeating: "a", count: 45)
        let message = String(repeating: "🍎", count: 200)
        let literal = String(message.prefix(64))
        XCTAssertNotNil(SendCheck(id: id, ifMissing: .image, message: message, whenContains: literal))
        for invalid in ["", "0a", "A", "a_b", "á", id + "a"] {
            XCTAssertNil(SendCheck(id: invalid, ifMissing: .image, message: message))
        }
        for invalid in ["", "  ", "a\n", "b\t", "a\u{7f}", "a\u{2028}", message + "x"] {
            XCTAssertNil(SendCheck(id: id, ifMissing: .video, message: invalid))
            XCTAssertNil(SendCheck(id: id, ifMissing: .video, message: message, whenContains: invalid))
        }
        XCTAssertNil(SendCheck(id: id, ifMissing: .file, message: message, whenContains: literal + "x"))
    }

    func testSourceOrderAndLiteralMatching() throws {
        let local = SendCheck(id: "proof", ifMissing: .image, message: "Screenshot?", whenContains: "É.*a")!
        let remote = try SendCheck.parseDescriptor(descriptor([rule]))
        let results = sendFindings(message: "xÉ.*Ab", mediaTypes: [], local: [local, local], discovered: remote)
        XCTAssertEqual(results.map(\.source), [.local, .destination])
        XCTAssertEqual(results.map(\.check), [local] + remote)
        for text in ["é.*a", "Éabc", "E\u{301}.*a"] {
            XCTAssertEqual(sendFindings(message: text, mediaTypes: [], local: [local]), [])
        }
        XCTAssertEqual(sendFindings(message: "É.*a", mediaTypes: [], local: Array(repeating: local, count: 17)), [])
    }

    func testEvidence() {
        let rules = [SendCheck.Evidence.message, .file, .image, .video].map {
            SendCheck(id: $0.rawValue, ifMissing: $0, message: "Missing")!
        }
        XCTAssertEqual(sendFindings(message: " \n", mediaTypes: [], local: rules).count, 4)
        XCTAssertEqual(sendFindings(message: nil, mediaTypes: ["image/png", "VIDEO/mp4"], local: rules)
            .map { $0.check.ifMissing }, [.message])
        XCTAssertEqual(sendFindings(message: "ok", mediaTypes: ["text/plain"], local: rules)
            .map { $0.check.ifMissing }, [.image, .video])
    }

    func testOrigin() throws {
        for origin in ["https://example.org:9000", "http://127.0.0.1", "http://localhost", "http://[::1]"] {
            let url = URL(string: origin + "/private?q=1#fragment")!
            XCTAssertEqual(try SendCheck.descriptorURL(url).absoluteString, origin + "/.well-known/ufb.json")
        }
        for site in ["http://localhost.example", "https://user@example.org", "file:///tmp", "relative"] {
            XCTAssertThrowsError(try SendCheck.descriptorURL(URL(string: site)!))
        }
    }
}
