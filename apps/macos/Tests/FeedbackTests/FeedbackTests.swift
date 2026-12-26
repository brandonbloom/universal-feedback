import AppKit
import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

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
        let app = SelectedApp(name: "Example", version: "1")
        model.choices.setUsual(.never, for: .app)
        model.suggestion = app
        model.draft.message = "  A suggestion  "
        model.review()
        let first = try XCTUnwrap(model.report?.report)
        XCTAssertNil(first.fields["app"])
        XCTAssertEqual(first.message, "A suggestion")
        model.edit()
        model.review()
        XCTAssertEqual(first.id, model.report?.report.id)
        model.edit()
        model.includesAppDetails = true
        model.review()
        XCTAssertNotEqual(first.id, model.report?.report.id)
        XCTAssertEqual(model.report?.report.fields["app"], "Example")
        XCTAssertEqual(model.report?.report.fields["version"], "1")
        model.edit()
        model.includesAppDetails = false
        XCTAssertNil(try model.draft.review().report.fields["app"])
        XCTAssertEqual(model.suggestion, app)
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
        XCTAssertEqual(report.report.files, ["attachments/demo.txt": original])
        XCTAssertEqual(report.report.message, "")
        draft.remove(report.draft.files[0].id)
        XCTAssertThrowsError(try draft.review())
        XCTAssertNotEqual(report.report.id, draft.id)
        let archive = try report.report.archive()
        XCTAssertTrue(archive.contains(original))
        XCTAssertFalse(archive.contains(Data(url.path.utf8)))
        XCTAssertTrue(archive.contains(Data("attachments/demo.txt".utf8)))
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
        for port in ["", "65536", "0", "8@host", "80/path"] { XCTAssertNil(LocalReceiver.endpoint(port: port)) }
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
        let report = try draft.review().report
        try approval.record(report)
        let url = folder.appendingPathComponent(report.id.uuidString.lowercased() + ".sha256")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertThrowsError(try approval.record(report))
    }

    @MainActor
    func testGoInterop() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["FEEDBACK_TEST_PORT"], let url = LocalReceiver.endpoint(port: port),
              Int(port)! >= 49152, let cli = env["FEEDBACK_TEST_CLI"] else {
            throw XCTSkip("Requires disposable Go receiver and verifier")
        }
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
        try report.report.archive().write(to: bundle)
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: cli)
        verify.arguments = ["verify", bundle.path]
        try verify.run()
        verify.waitUntilExit()
        XCTAssertEqual(verify.terminationStatus, 0)
        let index = folder.deletingLastPathComponent().appendingPathComponent("history")
        let recent = RecentFeedback(directory: index)
        recent.install(in: NSMenu(), composer: model, actions: DraftActions())
        let lost = Connection { request in
            let answer = try await Connection.direct.perform(request)
            if request.httpMethod == "POST" { throw URLError(.networkConnectionLost) }
            return answer
        }
        await model.send(report, to: url, connection: lost)
        XCTAssertTrue(recent.entries.isEmpty)
        XCTAssertNil(model.receipt)
        XCTAssertFalse(model.sent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        for _ in 0..<2 {
            await model.send(report, to: url)
            XCTAssertTrue(model.sent, model.status)
            model.edit()
        }
        let fm = FileManager.default
        let name = report.report.id.uuidString.lowercased() + ".sha256"
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path), [name])
        let proof = folder.appendingPathComponent(name)
        XCTAssertEqual(try String(contentsOf: proof, encoding: .utf8), Data("Sample e\u{301} 🧪\nsecond line".utf8).sha256)
        XCTAssertEqual(try fm.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(try fm.attributesOfItem(atPath: proof.path)[.posixPermissions] as? Int, 0o600)
        let entry = try XCTUnwrap(RecentFeedback(directory: index).entries.first)
        let stored = try await Connection.direct.report(XCTUnwrap(entry.report))
        XCTAssertEqual(stored.id, report.report.id.uuidString.lowercased())
        XCTAssertEqual(stored.missing ?? [], [])
        let page = try XCTUnwrap(stored.page.flatMap(URL.init(string:)))
        XCTAssertTrue(LocalReceiver.owns(page, at: url))
        let site = try await Site.find(url.absoluteString)
        let history = try await Connection.direct.reports(XCTUnwrap(site.reports))
        XCTAssertEqual(history.reports.count, 2)
    }
}

final class MediaAttachmentTests: XCTestCase {
    func testRemovingTargetPreservesOtherComments() throws {
        var draft = Draft()
        let files = [Evidence(name: "a.png", mediaType: "image/png"), Evidence(name: "b.mp4", mediaType: "video/mp4")]
        draft.append(files)
        draft.notes = [FileNote(file: files[0].id, comment: "Here", x: 0.2, y: 0.4),
                       FileNote(file: files[1].id, comment: "Pause", startMS: 10)]
        XCTAssertNotNil(try draft.review().report.files[FileComment.path])
        draft.remove(files[0].id)
        XCTAssertEqual(draft.notes.map(\.file), [files[1].id])
        draft.remove(files[1].id)
        XCTAssertTrue(draft.files.isEmpty && draft.notes.isEmpty)
    }

    func testReportNamesFilesAndDetails() throws {
        var draft = Draft()
        let files = [Evidence(name: "Photo.png", mediaType: "image/png", "one"), Evidence(name: "photo.png", mediaType: "image/png", "two")]
        draft.append(files)
        draft.title = FeedbackTitle(text: "Order")
        draft.app = SelectedApp(name: "Corkboard", version: "2.1")
        draft.message = " Before\n"
        draft.place(files[1], at: nil)
        draft.notes = [FileNote(file: files[1].id, comment: "Here", x: 0.25, y: 0.5)]
        let report = try draft.review().report
        XCTAssertEqual(report.message, "Before\n\n![photo.png](<attachments/photo (2).png>)")
        XCTAssertEqual(report.files["attachments/photo (2).png"], Data("two".utf8))
        XCTAssertEqual(report.fields, ["subject": "Order", "app": "Corkboard", "version": "2.1",
                                       "via": ReportingApp.current.via])
        let comments = try XCTUnwrap(report.files[FileComment.path])
        XCTAssertTrue(String(decoding: comments, as: UTF8.self).contains(#""file" : "attachments/photo (2).png""#))
    }
}
