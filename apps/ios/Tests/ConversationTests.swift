import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class ConversationTests: XCTestCase {
    private let address = URL(string: "https://example.org/reports/1")!

    @MainActor private func sentReport() throws -> (report: Report, library: Library) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var report = Report(message: "The list is empty.", destination: "https://example.org")
        report.frozen = try report.sentCopy()
        report.receipt = Receipt(report: address)
        report.delivered = true
        try library.save(report)
        return (report, library)
    }

    private func thread(_ messages: [[String: Any]], needsReply: Bool = false) -> Connection {
        Connection { request in
            try answer(request, ["report": "https://example.org/reports/1", "received": "2026-12-20T12:00:00Z",
                                 "needsReply": needsReply, "messages": messages])
        }
    }

    @MainActor func testMarksOnlyAnUnansweredQuestion() async throws {
        let (report, library) = try sentReport()
        let conversation = try Conversation(report, in: library)
        XCTAssertFalse(conversation.takesReply)
        let question = ["id": "1", "from": "team", "time": "2026-12-20T12:00:00.123Z", "text": "Which list?"]
        await conversation.load { FollowUp(address: address, connection: thread([question], needsReply: true)) }
        XCTAssertTrue(conversation.takesReply)
        XCTAssertEqual(conversation.messages.map(\.asks), [true])
        XCTAssertNotNil(conversation.messages.first?.date)
        let reply = ["id": "2", "from": "reporter", "text": "The first."]
        await conversation.load { FollowUp(address: address, connection: thread([question, reply], needsReply: true)) }
        XCTAssertEqual(conversation.messages.map(\.asks), [false, false])
    }

    @MainActor func testKeepsAnUnfinishedReplyAndWhatWasSent() async throws {
        let (report, library) = try sentReport()
        let conversation = try Conversation(report, in: library)
        conversation.reply.message = "It happens again."
        try conversation.reply.attach(Data([1]), name: "photo.png", type: "image/png")
        try conversation.store.keep(conversation.reply)
        XCTAssertEqual(library.entries.count, 1)

        let reopened = try Conversation(report, in: library)
        XCTAssertEqual(reopened.reply.message, "It happens again.")
        let accepts = Connection { try answer($0, [:], status: 201) }
        try await reopened.reply.reply(to: address, using: accepts) { try reopened.record($0) }
        XCTAssertTrue(reopened.reply.isBlank)
        XCTAssertEqual(reopened.messages.first?.copy?.files.first?.bytes, Data([1]))
        XCTAssertEqual(try library.load(report.id).message, "The list is empty.")

        // The receiver’s copy takes the place of the one shown until then.
        let id = try XCTUnwrap(reopened.messages.first?.copy?.frozen?.id.uuidString.lowercased())
        await reopened.load { FollowUp(address: address, connection: thread([["id": id, "from": "reporter", "text": "It happens again."]])) }
        XCTAssertEqual(reopened.messages.map(\.id), [id])
        XCTAssertNotNil(reopened.messages.first?.copy)

        try library.delete(report.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.store.folder.path))
    }

    @MainActor func testRetriesTheSameReply() async throws {
        let (report, library) = try sentReport()
        let conversation = try Conversation(report, in: library)
        conversation.reply.message = "It happens again."
        let id = conversation.reply.id
        do {
            try await conversation.reply.reply(to: address, using: Connection { _ in throw URLError(.timedOut) }) { try conversation.record($0) }
            XCTFail("Expected a failure")
        } catch is URLError {}
        let reopened = try Conversation(report, in: library)
        XCTAssertEqual(reopened.reply.frozen?.id, id)
        XCTAssertTrue(reopened.takesReply)
        let retry = Connection { request in
            XCTAssertTrue(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(id.uuidString.lowercased()))
            return try answer(request, [:], status: 201)
        }
        try await reopened.reply.reply(to: address, using: retry) { try reopened.record($0) }
        XCTAssertEqual(reopened.messages.count, 1)
    }

    @MainActor func testARefusedReplyCanBeEdited() async throws {
        let (report, library) = try sentReport()
        let conversation = try Conversation(report, in: library)
        conversation.reply.message = "It happens again."
        do {
            try await conversation.reply.reply(to: address, using: Connection { try answer($0, [:], status: 413) }) { try conversation.record($0) }
            XCTFail("Expected a refusal")
        } catch let refusal as RefusedReport { XCTAssertEqual(refusal.status, 413) }
        XCTAssertNil(conversation.reply.frozen)
        XCTAssertEqual(conversation.reply.message, "It happens again.")
    }

    @MainActor func testSaysWhyThereIsNoConversation() async throws {
        let (report, library) = try sentReport()
        let conversation = try Conversation(report, in: library)
        for (status, failure) in [(404, Conversation.Failure.gone), (401, .signIn), (500, .unavailable)] {
            await conversation.load { FollowUp(address: address, connection: Connection { try answer($0, [:], status: status) }) }
            XCTAssertEqual(conversation.failure, failure)
        }
        await conversation.load { throw Issue.account }
        XCTAssertEqual(conversation.failure, .otherAccount)
        XCTAssertFalse(conversation.takesReply)
    }
}
