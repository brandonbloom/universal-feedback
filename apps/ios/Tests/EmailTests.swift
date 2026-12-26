import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class EmailTests: XCTestCase {
    @MainActor func testAnIssueTakesTheReportButNotASecurityProblem() throws {
        var report = Report(message: "Sample", destination: "github.com/Example/Board/issues/12")
        XCTAssertEqual(report.handoverMatch()?.name, "example/board")
        let message = try XCTUnwrap(report.handedMessage())
        XCTAssertEqual(message.body, "Sample")
        XCTAssertNil(IssueForm(message)?.paste)
        let place = try XCTUnwrap(report.handoverMatch().flatMap(SendPlace.init))
        XCTAssertFalse(place.takesTrust)
        report.message = "Ask tester@example.invalid"
        XCTAssertEqual(try report.questions(for: place, choices: Choices()), [.address])

        report.security = true
        XCTAssertNil(report.handoverMatch())
        XCTAssertThrowsError(try report.markHandedOver())
        XCTAssertEqual(report.handoverMatch(contact: "security@example.org")?.handover, .email)
        report.security = false
        try report.markHandedOver()
        XCTAssertTrue(report.delivered)
        XCTAssertNil(report.receipt)
        XCTAssertEqual(report.destinationIcon, .github)
        XCTAssertNil(Entry(report).repository)
    }

    func testStepsNameWhatTheLinkCannotCarry() throws {
        var report = Report(message: "Sample", destination: "example/board")
        try report.attach(Data("Notes".utf8), name: "notes.txt", type: "text/plain")
        let message = try XCTUnwrap(report.handedMessage())
        XCTAssertEqual(IssueHandoff.steps(message, pastes: false), "Then add notes.txt to the issue.")
    }

    func testEmailReplacesTheReceiver() throws {
        var report = Report(message: "See my notes", destination: " sam@example.org ")
        report.signed = false
        XCTAssertEqual(report.email, "sam@example.org")
        XCTAssertThrowsError(try report.origin())
        try report.attach(Data("Notes".utf8), name: "notes.txt", type: "text/plain")
        let message = try XCTUnwrap(report.handedMessage())
        XCTAssertEqual(message.to, "sam@example.org")
        XCTAssertEqual(message.body, "See my notes")
        XCTAssertEqual(message.files.map(\.name), ["notes.txt"])
        report.destination = "https://example.invalid"
        XCTAssertNil(try report.handedMessage())
        XCTAssertThrowsError(try report.markHandedOver())
    }

    @MainActor func testMarkingSentLocksAndConfirms() throws {
        var report = Report(message: "Sample", destination: "sam@example.org")
        try report.markHandedOver()
        XCTAssertTrue(report.delivered)
        XCTAssertNil(report.receipt)
        XCTAssertEqual(Entry(report).status, "Sent")
        XCTAssertNil(Entry(report).tracked)
        var confirmation = SendConfirmation()
        confirmation.show(afterSaving: report)
        XCTAssertTrue(confirmation.isPresented(for: report))
        XCTAssertThrowsError(try report.markHandedOver())
    }

    @MainActor func testSecurityProblemGoesToItsContactAndLeavesNoCopy() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var report = Report(message: "Sample", destination: "example.org")
        report.signed = false
        let saved = DraftSnapshot(report)
        report.security = true
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        try library.save(report)
        report = try library.load(report.id)
        XCTAssertEqual(try report.written().fields["security"], "yes")

        let message = try XCTUnwrap(report.handedMessage(contact: "security@example.org"))
        XCTAssertEqual(message.to, "security@example.org")
        XCTAssertEqual(message.body, "Sample\n\nSecurity: yes")
        try report.markHandedOver(contact: "security@example.org")
        try library.finish(report)
        XCTAssertTrue(library.entries.isEmpty)
        XCTAssertThrowsError(try library.load(report.id))

        report.security = false
        XCTAssertNil(try report.written().fields["security"])
        try library.finish(report)
        XCTAssertEqual(library.entries.map(\.status), ["Sent"])
    }

    @MainActor func testAutosaveKeepsTheAddress() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        let report = Report(message: "Sample", destination: "sam@example.org")
        try library.keep(report)
        XCTAssertEqual(try library.load(report.id).destination, "sam@example.org")
    }
}
