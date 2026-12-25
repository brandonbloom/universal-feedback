import XCTest
@testable import Feedback

final class EmailTests: XCTestCase {
    func testEmailReplacesTheReceiver() throws {
        var report = Report(message: "See my notes", destination: " sam@example.org ")
        XCTAssertEqual(report.email, "sam@example.org")
        XCTAssertThrowsError(try report.origin())
        try report.attach(Data("Notes".utf8), name: "notes.txt", type: "text/plain")
        let message = try XCTUnwrap(report.emailMessage(signature: nil))
        XCTAssertEqual(message.to, "sam@example.org")
        XCTAssertEqual(message.body, "See my notes")
        XCTAssertEqual(message.files.map(\.name), ["notes.txt"])
        XCTAssertNil(try report.emailWarning(message))
        report.destination = "https://example.invalid"
        XCTAssertNil(try report.emailMessage(signature: EmailMessage.mention))
        XCTAssertThrowsError(try report.markEmailed())
    }

    func testWarnsAboutAMissingScreenshot() throws {
        let report = Report(message: "See screenshot", destination: "sam@example.org")
        let message = try XCTUnwrap(report.emailMessage(signature: EmailMessage.mention))
        let warning = try XCTUnwrap(report.emailWarning(message))
        XCTAssertTrue(warning.contains("sam@example.org"))
        XCTAssertTrue(warning.contains("screenshot"))
    }

    @MainActor func testMarkingSentLocksAndConfirms() throws {
        var report = Report(message: "Sample", destination: "sam@example.org")
        try report.markEmailed()
        XCTAssertTrue(report.delivered)
        XCTAssertNil(report.receipt)
        XCTAssertEqual(Entry(report).status, "Sent")
        XCTAssertNil(Entry(report).tracked)
        var confirmation = SendConfirmation()
        confirmation.show(afterSaving: report)
        XCTAssertTrue(confirmation.isPresented(for: report))
        XCTAssertThrowsError(try report.markEmailed())
    }

    @MainActor func testSecurityProblemGoesToItsContactAndLeavesNoCopy() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var report = Report(message: "Sample", destination: "example.org")
        let saved = DraftSnapshot(report)
        report.security = true
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        try library.save(report)
        report = try library.load(report.id)
        XCTAssertEqual(try report.written().fields["security"], "yes")

        let message = try XCTUnwrap(report.emailMessage(signature: nil, contact: "security@example.org"))
        XCTAssertEqual(message.to, "security@example.org")
        XCTAssertEqual(message.body, "Sample\n\nSecurity: yes")
        try report.markEmailed(contact: "security@example.org")
        try library.finish(report)
        XCTAssertTrue(library.entries.isEmpty)
        XCTAssertThrowsError(try library.load(report.id))

        report.security = false
        XCTAssertNil(try report.written().fields["security"])
        try library.finish(report)
        XCTAssertEqual(library.entries.map(\.status), ["Sent"])
    }

    @MainActor func testRecoveryKeepsTheAddress() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var recovery = DraftRecovery()
        let report = Report(message: "Sample", destination: "sam@example.org")
        try recovery.update(report, dirty: true, in: library)
        XCTAssertEqual(try library.load(report.id).destination, "sam@example.org")
    }
}
