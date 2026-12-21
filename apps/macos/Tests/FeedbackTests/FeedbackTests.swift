import AppKit
import CryptoKit
import XCTest
import UFB
@testable import Feedback

final class FeedbackTests: XCTestCase {
    func testOneMenuOwnerAcrossBuilds() throws {
        let file = try sample(Data())
        try withExtendedLifetime(XCTUnwrap(InstanceLock(file))) { _ in
            XCTAssertNil(InstanceLock(file))
        }
        XCTAssertNotNil(InstanceLock(file))
    }

    private func sample(_ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("demo.txt")
        try data.write(to: file)
        return file
    }

    @MainActor
    func testFileDropKeepsMessageAndSnapshotsAttachments() async throws {
        _ = NSApplication.shared
        let model = Composer()
        let text = try XCTUnwrap(MessageTextView.scrollableTextView().documentView as? MessageTextView)
        text.model = model
        text.string = "My report"
        text.didChangeText()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let files = try [sample(Data([1])), sample(Data([2]))]
        XCTAssertTrue(board.writeObjects(files as [NSURL]))
        XCTAssertTrue(text.attachFiles(from: board))
        XCTAssertFalse(text.attachFiles(from: board))
        for url in files { try FileManager.default.removeItem(at: url) }
        while model.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.draft.message, "My report")
        XCTAssertEqual(model.draft.files.map(\.bytes), [Data([1]), Data([2])])
        model.review()
        XCTAssertFalse(text.attachFiles(from: board))
        model.edit()
        board.clearContents()
        board.setString(files[0].path, forType: .string)
        XCTAssertFalse(text.attachFiles(from: board))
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
        model.includesAppDetails = true
        model.review()
        XCTAssertNotEqual(first.id, model.report?.manifest.id)
        XCTAssertEqual(model.report?.manifest.app, model.suggestion)
        model.edit()
        model.includesAppDetails = false
        XCTAssertNil(try model.draft.review().manifest.app)
        XCTAssertEqual(model.suggestion, "Example · org.example · 1")
        model.reset()
        XCTAssertNil(model.draft.app)
        XCTAssertNil(model.suggestion)
        XCTAssertThrowsError(try model.draft.review())
    }

    @MainActor
    func testAttachmentNoticeTracksSelection() throws {
        let model = Composer()
        XCTAssertNil(model.attachmentNotice)
        let file = try sample(Data([1]))
        try model.draft.add([file])
        XCTAssertEqual(model.attachmentNotice, "1 file · Filenames and full contents are included unchanged.")
        try model.draft.add([file])
        XCTAssertEqual(model.attachmentNotice, "2 files · Filenames and full contents are included unchanged.")
        for file in model.draft.files { model.draft.remove(file.id) }
        XCTAssertNil(model.attachmentNotice)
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

    func testApprovalRequiresExplicitLaunchOptions() throws {
        XCTAssertNil(Approval(arguments: ["UFBPort": "50001"]))
        XCTAssertNil(Approval(arguments: ["UFBApprovalDirectory": "/tmp"]))
        XCTAssertNil(Approval(arguments: ["UFBPort": "50001", "UFBApprovalDirectory": "relative"]))
        let file = try sample(Data([1]))
        let folder = file.deletingLastPathComponent().appendingPathComponent("approved")
        let approval = try XCTUnwrap(Approval(arguments: ["UFBPort": "50001", "UFBApprovalDirectory": folder.path]))
        var draft = Draft()
        try draft.add([file])
        let report = try draft.review()
        try approval.record(report.manifest)
        let url = folder.appendingPathComponent(report.manifest.id.uuidString.lowercased() + ".sha256")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertThrowsError(try approval.record(report.manifest))
    }

    @MainActor
    func testGoInterop() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["FEEDBACK_TEST_PORT"], let url = LocalTransport.endpoint(port: port),
              Int(port)! >= 49152, let cli = env["FEEDBACK_TEST_CLI"] else {
            throw XCTSkip("Requires disposable Go receiver and verifier")
        }
        let client = Client(base: url, transport: LocalTransport())
        let file = try sample(Data(repeating: 65, count: (1 << 20) + 5))
        let folder = file.deletingLastPathComponent().appendingPathComponent("approved")
        let model = Composer()
        model.port = port
        var draft = Draft()
        draft.message = "  Sample e\u{301} 🧪\nsecond line  "
        let note = try draft.review()
        await model.send(note, to: url)
        XCTAssertTrue(model.sent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        model.edit()
        model.approval = Approval(arguments: ["UFBPort": "12345", "UFBApprovalDirectory": folder.path])
        XCTAssertFalse(model.approvesMessage)
        await model.send(note, to: url)
        XCTAssertTrue(model.sent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        model.edit()
        model.approval = Approval(arguments: ["UFBPort": port, "UFBApprovalDirectory": folder.path])
        XCTAssertTrue(model.approvesMessage)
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
        let index = folder.deletingLastPathComponent().appendingPathComponent("history")
        let recent = RecentFeedback(directory: index)
        recent.install(in: NSMenu(), composer: model) {}
        await model.send(report, to: url, transport: LostUploadResponse())
        XCTAssertTrue(recent.entries.isEmpty)
        XCTAssertEqual(model.receipt?.id, report.manifest.id)
        XCTAssertFalse(model.sent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let partial = try await client.read(report.manifest.id)
        XCTAssertEqual(partial.transfers.first?.offset, 1 << 20)
        XCTAssertEqual(partial.transfers.first?.complete, false)
        for _ in 0..<2 {
            await model.send(report, to: url)
            XCTAssertTrue(model.sent, model.status)
            model.edit()
        }
        let fm = FileManager.default
        let name = report.manifest.id.uuidString.lowercased() + ".sha256"
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [name])
        let proof = folder.appendingPathComponent(name)
        let expected = SHA256.hash(data: Data("Sample e\u{301} 🧪\nsecond line".utf8))
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(try Data(contentsOf: proof), Data(expected.utf8))
        XCTAssertEqual(try fm.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(try fm.attributesOfItem(atPath: proof.path)[.posixPermissions] as? Int, 0o600)
        model.port = "12345"
        let entry = try XCTUnwrap(RecentFeedback(directory: index).entries.first)
        let destination = try XCTUnwrap(entry.endpoint(approval: nil))
        XCTAssertEqual(destination, url)
        let reader = Client(base: destination, transport: LocalTransport())
        let snapshot = try await entry.read(using: reader)
        let attachment = try XCTUnwrap(snapshot.manifest.artifacts.first)
        let downloaded = try await reader.download(attachment, from: entry.id)
        XCTAssertEqual(downloaded, report.files[0].bytes)
        let mismatch = SentFeedback(try Manifest(id: entry.id, message: "Other"))
        do {
            _ = try await mismatch.read(using: reader)
            XCTFail("Expected a mismatched local entry to fail verification")
        } catch FeedbackError.integrity {}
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

final class MediaAttachmentTests: XCTestCase {
    func testRemovingTargetPreservesOtherComments() throws {
        var draft = Draft()
        let files = ["image/png", "video/mp4"].map { type in
            let bytes = Data(type.utf8)
            return Evidence(info: Artifact(name: "example", mediaType: type, data: bytes), bytes: bytes)
        }
        draft.append(files)
        try draft.setComments([
            MediaComment(artifactID: files[0].id, comment: "Here", x: 0.2, y: 0.4),
            MediaComment(artifactID: files[1].id, comment: "Pause", startMS: 10)
        ])
        XCTAssertFalse(try draft.review().archive().isEmpty)
        try draft.removeWithComments(files[0])
        XCTAssertEqual(try draft.files.comments().map(\.artifactID), [files[1].id])
        try draft.removeWithComments(files[1])
        XCTAssertTrue(draft.files.isEmpty)
    }
}
