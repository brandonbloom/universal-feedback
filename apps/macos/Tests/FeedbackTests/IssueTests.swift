import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class IssueTests: XCTestCase {
    private func message(_ draft: Draft) throws -> EmailMessage {
        let reviewed = try draft.review()
        return EmailMessage(to: "example/board", draft: reviewed.draft, fields: reviewed.report.fields, signature: nil)
    }

    func testFormHasTheWholeReportOrSaysWhatToPaste() throws {
        var draft = Draft(message: "50% & more?\nÜber #1 +1")
        let form = try XCTUnwrap(IssueForm(message(draft)))
        XCTAssertNil(form.paste)
        XCTAssertEqual(form.link.absoluteString, "https://github.com/example/board/issues/new?title=50%25%20%26%20more%3F" +
            "&body=50%25%20%26%20more%3F%0A%C3%9Cber%20%231%20%2B1")

        draft.title = FeedbackTitle(text: "Long")
        draft.message = String(repeating: "ü ", count: 2000)
        let long = try XCTUnwrap(IssueForm(message(draft)))
        XCTAssertEqual(long.link.absoluteString, "https://github.com/example/board/issues/new?title=Long")
        XCTAssertEqual(long.paste, try message(draft).body)
    }

    @MainActor
    func testOpensAnIssueWithoutTheSignatureAndRemembersTheRepository() async throws {
        let model = Composer(), page = FakePage()
        model.takers[.github] = page
        var sent: SentFeedback?
        model.didSend = { [weak model] reviewed, delivery in
            XCTAssertNil(delivery)
            sent = SentFeedback(reviewed, email: model?.email, address: model?.external?.url)
        }
        model.draft.title = FeedbackTitle(text: "Filters")
        model.draft.message = "Search loses filters. Ask tester@example.invalid"
        model.draft.signed = true
        // Command-Return works before the address is finished.
        model.enterDestination("github.com/Example/Board/issues/12")
        XCTAssertTrue(model.canSend)
        XCTAssertEqual(model.sender.text, "Your GitHub account")
        await model.handOver { XCTFail() }
        // Others may read an issue, so an address is worth a question.
        XCTAssertEqual(model.sendChecks?.questions, [.address])
        XCTAssertTrue(page.opened.isEmpty)
        var closed = false
        await model.handOver(confirmed: model.sendChecks) { closed = true }
        XCTAssertTrue(closed)
        XCTAssertEqual(page.opened.map(\.to), ["example/board"])
        XCTAssertEqual(page.opened.map(\.subject), ["Filters"])
        XCTAssertEqual(page.opened.map(\.body), ["Search loses filters. Ask tester@example.invalid"])
        XCTAssertFalse(model.hasDraft)

        let entry = try JSONDecoder().decode(SentFeedback.self, from: JSONEncoder().encode(XCTUnwrap(sent)))
        XCTAssertEqual(entry.handedTo?.way, .github)
        XCTAssertEqual(entry.handedTo?.name, "example/board")
        let place = try XCTUnwrap(model.choices.destinations.first)
        XCTAssertEqual(place.id, "ufb+github://github.com/example/board")
        XCTAssertEqual(place.icon, .github)
        XCTAssertEqual(place.address, "example/board")
        let suggestion = try XCTUnwrap(model.destinationSuggestions(for: "board").first)
        XCTAssertEqual(suggestion.title, "example/board")
        model.enterDestination(try XCTUnwrap(suggestion.address))
        XCTAssertEqual(model.handoverMatch?.name, "example/board")
    }

    @MainActor
    func testKeepsTheDraftIfNothingOpens() async throws {
        let model = Composer(), page = FakePage()
        page.problem = Problem("Couldn’t open your browser.")
        model.takers[.github] = page
        model.draft.title = FeedbackTitle(text: "Filters")
        model.draft.message = "Search loses filters"
        model.enterDestination("example/board")
        await model.handOver { XCTFail() }
        XCTAssertEqual(model.status, "Couldn’t open your browser.")
        XCTAssertTrue(model.hasDraft)
        XCTAssertTrue(model.choices.destinations.isEmpty)
        // GitHub shows who wrote an issue.
        page.problem = nil
        model.draft.from = Sender.anonymous
        await model.handOver { XCTFail() }
        XCTAssertEqual(model.status, Sender.brokenPromiseNote)
        XCTAssertTrue(page.opened.isEmpty)
    }

    @MainActor
    func testSaysWhatTheLinkCannotCarry() throws {
        var draft = Draft(message: String(repeating: "word ", count: 2000))
        draft.append([samplePhoto()])
        XCTAssertEqual(IssuePage().questions(about: try message(draft)), [.paste, .unattachedIssue(["Photo.jpg"])])
        XCTAssertEqual(IssuePage().questions(about: try message(Draft(message: "Short"))), [])
    }
}

@MainActor private final class FakePage: Taker {
    var opened = [EmailMessage]()
    var problem: Problem?
    func questions(about message: EmailMessage) -> [SendQuestion] { [] }
    func open(_ message: EmailMessage) throws {
        if let problem { throw problem }
        opened.append(message)
    }
}
