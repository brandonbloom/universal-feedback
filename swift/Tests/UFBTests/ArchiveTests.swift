import XCTest
import UFB

final class ArchiveTests: XCTestCase {
    private let bytes = Data("abc".utf8)

    func testReportingApp() throws {
        let report = try Manifest(message: "Sample", app: "Player", reportingApp: "test@example.org",
                                  reportingAppVersion: "1.2")
        let copy = try JSONDecoder().decode(Manifest.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(copy.app, "Player")
        XCTAssertEqual(copy.reportingApp, "test@example.org")
        XCTAssertEqual(copy.reportingAppVersion, "1.2")
        XCTAssertEqual(try copy.review().first?.flags, ["email"])
        let yaml = "reportingApp: \"test@example.org\"\nreportingAppVersion: \"1.2\"\n"
        XCTAssertNotNil(try copy.archive().range(of: Data(yaml.utf8)))
        let limit = String(repeating: "🎧", count: 120)
        XCTAssertNoThrow(try Manifest(message: "Sample", reportingApp: limit, reportingAppVersion: limit))
        for invalid: String? in [nil, "", " ", "a\rb", "a\nb", limit + "x"] {
            XCTAssertThrowsError(try Manifest(message: "Sample", reportingApp: invalid, reportingAppVersion: "1"))
            XCTAssertThrowsError(try Manifest(message: "Sample", reportingApp: "Client", reportingAppVersion: invalid))
        }
    }

    func testLegacyDraftSubject() throws {
        let original = try Manifest(message: "Note", subject: "Heading", subjectSource: "generated")
        let encoded = try JSONEncoder().encode(original)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("title"))
        let legacy = text.replacingOccurrences(of: "subject", with: "title")
        let decoded = try JSONDecoder().decode(Manifest.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.subject, original.subject)
        XCTAssertEqual(decoded.subjectSource, "generated")
        let mixed = legacy.replacingOccurrences(of: "titleSource", with: "subjectSource")
        XCTAssertThrowsError(try JSONDecoder().decode(Manifest.self, from: Data(mixed.utf8)))
    }

    func testSubjects() throws {
        let original = try Manifest(message: "Feedback", subject: "Contact test@example.org", subjectSource: "generated")
        let encoded = try JSONEncoder().encode(original)
        let copy = try JSONDecoder().decode(Manifest.self, from: encoded)
        XCTAssertEqual(copy.subject, original.subject)
        XCTAssertEqual(copy.subjectSource, "generated")
        XCTAssertEqual(try copy.review().first?.flags, ["email"])
        let zip = try copy.archive()
        XCTAssertNotNil(zip.range(of: Data("subject: \"Contact test@example.org\"\nsubjectSource: \"generated\"\n".utf8)))
        XCTAssertThrowsError(try Manifest(subject: "Only"))
        XCTAssertThrowsError(try Manifest(message: "Feedback", subjectSource: "generated"))
        XCTAssertThrowsError(try Manifest(message: "Feedback", subject: "Summary", subjectSource: "other"))
        XCTAssertNil(try Manifest(message: "Feedback", subject: String(repeating: "🎧", count: 120)).subjectSource)
        for invalid in [" ", "x\ry", "x\ny", "x\r\ny", String(repeating: "🎧", count: 121)] {
            XCTAssertThrowsError(try Manifest(message: "Feedback", subject: invalid))
        }
    }

    func testExport() throws {
        let file = Artifact(name: "../../🎧.txt", mediaType: "text/plain", data: bytes,
                            profile: "example.org/test/v1", source: "Synthetic")
        XCTAssertEqual(file.sha256, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let binary = Data([0, 255, 128])
        let image = Artifact(name: "bytes", mediaType: "application/octet-stream", data: binary)
        let manifest = try Manifest(artifacts: [file, image])
        let zip = try manifest.archive(parts: [file.id: bytes, image.id: binary])
        XCTAssertTrue(zip.starts(with: [80, 75, 3, 4]))
        XCTAssertNotNil(zip.range(of: Data(("artifacts/" + file.id.uuidString.lowercased()).utf8)))
        let note = try Manifest(message: "🎧").archive()
        XCTAssertTrue(note.suffix(22).starts(with: [80, 75, 5, 6]))
        if let path = ProcessInfo.processInfo.environment["UFB_SWIFT_FIXTURES"] {
            let dir = URL(fileURLWithPath: path)
            try note.write(to: dir.appendingPathComponent("note.ufb"), options: .withoutOverwriting)
            try zip.write(to: dir.appendingPathComponent("files.ufb"), options: .withoutOverwriting)
        }
    }

    func testInventoryAndIntegrity() throws {
        let file = Artifact(name: "log", mediaType: "text/plain", data: bytes)
        let manifest = try Manifest(artifacts: [file])
        XCTAssertThrowsError(try manifest.archive())
        XCTAssertThrowsError(try manifest.archive(parts: [UUID(): bytes]))
        XCTAssertThrowsError(try manifest.archive(parts: [file.id: bytes, UUID(): bytes]))
        XCTAssertThrowsError(try manifest.archive(parts: [file.id: Data("abd".utf8)]))
        XCTAssertThrowsError(try manifest.archive(parts: [file.id: Data()]))
        XCTAssertThrowsError(try Manifest(artifacts: [file, file]))
    }

    func testLimits() throws {
        let hash = String(repeating: "a", count: 64)
        func part(_ size: Int) -> Artifact {
            Artifact(name: "x", mediaType: "text/plain", size: size, sha256: hash)
        }
        XCTAssertNoThrow(try Manifest(artifacts: [part(128 << 20)]))
        XCTAssertThrowsError(try Manifest(artifacts: [part(128 << 20), part(Int.max)]))
        XCTAssertThrowsError(try Manifest(artifacts: [part(128 << 20), part(1)]))
        XCTAssertThrowsError(try Manifest(artifacts: [part(0)]))
        XCTAssertThrowsError(try Manifest(artifacts: (0..<17).map { _ in part(1) }))
        XCTAssertThrowsError(try Manifest(artifacts: [Artifact(name: "x", mediaType: "text/plain", size: 1, sha256: hash.uppercased())]))
        XCTAssertThrowsError(try Manifest(artifacts: [Artifact(name: "x", mediaType: "text/plain\n", data: bytes)]))
        XCTAssertThrowsError(try Manifest(message: "a", app: " "))
        XCTAssertThrowsError(try Manifest(message: "a", traceId: "ABC"))
        XCTAssertThrowsError(try Manifest(message: String(repeating: "🇺🇸", count: 8193)))
        let label = String(repeating: "\u{1}", count: 128)
        let files = (0..<16).map { _ in
            Artifact(name: label, mediaType: "text/plain", data: bytes, profile: label, source: label)
        }
        XCTAssertThrowsError(try Manifest(message: String(repeating: "\u{1}", count: 16384), artifacts: files))
    }

    func testReview() throws {
        let log = Data("token=synthetic Bearer abcdef".utf8)
        let text = Artifact(name: "log", mediaType: "text/plain", data: log)
        let opaque = Artifact(name: "file", mediaType: "application/octet-stream", data: bytes)
        let draft = try Manifest(message: "test@example.org", artifacts: [text, opaque])
        XCTAssertEqual(try draft.review().map(\.status), ["screened", "pending", "pending"])
        let review = try draft.review(parts: [text.id: log, opaque.id: bytes])
        XCTAssertEqual(review.map(\.flags), [["email"], ["authorization", "credential"], []])
        XCTAssertEqual(review.map(\.index), [nil, 1, 2])
        XCTAssertEqual(review.last?.status, "unchecked")
        XCTAssertThrowsError(try draft.review(parts: [text.id: bytes]))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(review), as: UTF8.self).contains("synthetic"))
    }
}

extension ArchiveTests {
    func testManifestSchema() throws {
        let schema = "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/manifest.schema.json"
        let id = UUID()
        func read(_ fields: String) throws -> Manifest {
            let json = """
            {"id":"\(id)","message":"Note"\(fields)}
            """
            return try JSONDecoder().decode(Manifest.self, from: Data(json.utf8))
        }
        let current = ",\"$schema\":\"\(schema)\""
        let old = ",\"ufb\":\"\(Wire.version)\""
        for report in [try Manifest(id: id, message: "Note"), try read(current), try read(old)] {
            XCTAssertEqual(report.id, id)
            let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]
            XCTAssertEqual(json?["$schema"] as? String, schema)
            XCTAssertNil(json?["ufb"])
            XCTAssertNotNil(try report.archive().range(of: Data("$schema: \"\(schema)\"\n".utf8)))
        }
        for invalid in ["", old + current, current + ",\"ufb\":null", current + "/",
                        current.replacingOccurrences(of: schema, with: schema + "/")] {
            XCTAssertThrowsError(try read(invalid))
        }
    }

    func testWireDefaults() throws {
        let message = """
        {"id":"\(UUID())","ufb":"\(Wire.version)","message":" test "}
        """
        let draft = try JSONDecoder().decode(Manifest.self, from: Data(message.utf8))
        XCTAssertTrue(draft.artifacts.isEmpty)
        XCTAssertEqual(draft.message, " test ")
        let wrong = message.replacingOccurrences(of: Wire.version, with: "other")
        XCTAssertThrowsError(try JSONDecoder().decode(Manifest.self, from: Data(wrong.utf8)))

        let file = Artifact(name: "log", mediaType: "text/plain", data: bytes)
        let json = """
        {"id":"\(file.id)","name":"log","mediaType":"text/plain","sha256":"\(file.sha256)","size":3}
        """
        XCTAssertEqual(try JSONDecoder().decode(Artifact.self, from: Data(json.utf8)).profile, "file")
    }
}
