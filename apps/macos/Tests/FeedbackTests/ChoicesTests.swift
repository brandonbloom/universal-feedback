import AppKit
import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class ChoicesTests: XCTestCase {
    private let shop = KnownDestination.id(email: "Support@shop.example")

    @MainActor
    func testRulesTrustAndForgettingSurviveARestart() throws {
        let name = "choices-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let choices = Choices(defaults)
        XCTAssertTrue(choices.isNew)
        XCTAssertEqual(choices.rule(.app, for: nil), .always)
        XCTAssertEqual(choices.rule(.location, for: shop), .never)
        choices.record(shop, name: "Support@shop.example", at: Date(timeIntervalSince1970: 1))
        choices.record("http://127.0.0.1:50124", name: "127.0.0.1:50124", at: Date(timeIntervalSince1970: 2))
        choices.setRule(.never, .app, for: shop, name: "Support@shop.example")
        choices.setUsual(.ask, for: .app)
        choices.setTrust(true, for: "http://127.0.0.1:50124", name: "127.0.0.1:50124")

        let again = Choices(defaults)
        XCTAssertFalse(again.isNew)
        XCTAssertEqual(again.destinations.map(\.address), ["127.0.0.1:50124", "Support@shop.example"])
        XCTAssertEqual(again.rule(.app, for: shop), .never)
        XCTAssertEqual(again.rule(.app, for: "http://127.0.0.1:50124"), .ask)
        XCTAssertTrue(again.trusts("http://127.0.0.1:50124"))
        again.setRule(nil, .app, for: shop, name: "Support@shop.example")
        XCTAssertEqual(again.rule(.app, for: shop), .ask)
        again.forget("http://127.0.0.1:50124")
        XCTAssertFalse(Choices(defaults).trusts("http://127.0.0.1:50124"))
    }

    @MainActor
    func testAnswersApplyToTheDraftAndTheRules() async throws {
        let model = Composer(), mail = Mail()
        model.takers[.email] = mail
        model.useEmail("support@shop.example")
        for kind in RuleKind.allCases { model.choices.setUsual(.ask, for: kind) }
        model.suggestion = SelectedApp(name: "Sample", version: "2")
        model.draft.title = FeedbackTitle(text: "Sign in with password: sunflower-42")
        model.draft.message = "The password: sunflower-42 fails, and so does token: tulip-77."
        let photo = samplePhoto()
        model.draft.append([photo])
        await model.handOver { XCTFail() }
        let checks = try XCTUnwrap(model.sendChecks)
        XCTAssertEqual(checks.questions, [.secret("sunflower-42"), .secret("tulip-77"), .app("Sample 2"), .locations(["Photo.jpg"])])
        let settled = try XCTUnwrap(model.answer(checks, with: SendAnswers(keptSecrets: ["tulip-77"], includesApp: false,
                                                                         includesLocations: true, remembered: [.app])))
        await model.handOver(confirmed: settled) {}
        XCTAssertNil(model.sendChecks)
        let email = try XCTUnwrap(mail.opened.first)
        XCTAssertEqual(email.subject, "Sign in with password: [removed]")
        XCTAssertTrue(email.body.hasPrefix("The password: [removed] fails, and so does token: tulip-77."))
        XCTAssertFalse(email.body.contains("Sample"))
        XCTAssertEqual(email.files.map(\.bytes), [photo.bytes])
        XCTAssertEqual(model.choices.rule(.app, for: KnownDestination.id(email: "support@shop.example")), .never)
        XCTAssertEqual(model.choices.rule(.location, for: KnownDestination.id(email: "support@shop.example")), .ask)
    }

    /// Answers can’t carry over to words that nobody was asked about.
    @MainActor
    func testAnswersForAnOldDraftDoNotCount() async throws {
        let model = Composer(), mail = Mail()
        model.takers[.email] = mail
        model.useEmail("support@shop.example")
        model.draft.title = FeedbackTitle(text: "Sample")
        model.draft.message = "See screenshot"
        await model.handOver { XCTFail() }
        let checks = try XCTUnwrap(model.sendChecks)
        model.draft.message = "See screenshot. password: sunflower-42"
        XCTAssertNil(model.answer(checks, with: SendAnswers()))
        await model.handOver(confirmed: checks) { XCTFail() }
        XCTAssertEqual(model.sendChecks?.questions, [.missing(.screenshot), .secret("sunflower-42")])
        XCTAssertTrue(mail.opened.isEmpty)
    }

    @MainActor
    func testPhotosLoseTheirLocationButNothingElse() async throws {
        let model = Composer()
        let photo = samplePhoto(), plain = try Evidence(image: sampleScreenshot(), name: "Plain")
        XCTAssertTrue(PhotoLocation.isIn(photo))
        XCTAssertFalse(PhotoLocation.isIn(plain))
        model.draft.message = "Before"
        model.draft.append([photo, plain])
        model.place([photo])
        model.draft.notes = [FileNote(file: photo.id, comment: "Here")]
        let first = try model.reviewed(), second = try model.reviewed()
        XCTAssertEqual(first.report, second.report)
        XCTAssertNotEqual(first.report.id, model.draft.id)
        XCTAssertEqual(first.report.files.keys.sorted(), try model.draft.review().report.files.keys.sorted())
        XCTAssertEqual(first.report.message, try model.draft.review().report.message)
        XCTAssertFalse(PhotoLocation.isIn(first.draft.files[0].bytes))
        XCTAssertEqual(first.draft.files[1].bytes, plain.bytes)
        XCTAssertEqual(first.draft.commentCounts, [first.draft.files[0].id: 1])
        // The pixels are the same.
        XCTAssertEqual(pixels(first.draft.files[0].bytes), pixels(photo.bytes))
        // The draft keeps the original, so the location can come back.
        XCTAssertEqual(model.draft.files.map(\.bytes), [photo.bytes, plain.bytes])
        model.draft.keepsLocation[photo.id] = true
        XCTAssertEqual(try model.reviewed().draft.files.map(\.bytes), [photo.bytes, plain.bytes])
    }

    private func pixels(_ data: Data) -> Data? {
        NSBitmapImageRep(data: data)?.cgImage?.dataProvider?.data as Data?
    }

    func testFindsPasswordsAndKeysButNotWordsAboutThem() {
        func found(_ text: String) -> [String] { Secrets.ranges(in: text).map { (text as NSString).substring(with: $0) } }
        XCTAssertEqual(found("password: sunflower-42, then OK"), ["sunflower-42"])
        XCTAssertEqual(found("API_KEY=\"abcd1234\"."), ["abcd1234"])
        XCTAssertEqual(found("Authorization: Bearer abc123def456"), ["abc123def456"])
        XCTAssertEqual(found("the token is ghp_0123456789abcdef"), ["ghp_0123456789abcdef"])
        XCTAssertEqual(found("https://sam:tulip77@shop.example/"), ["tulip77"])
        XCTAssertEqual(found("password: sunflower"), ["sunflower"])
        for text in ["Password: field is empty", "Basic search fails", "I forgot my password", "password: [removed]", "sam@example.org"] {
            XCTAssertEqual(found(text), [], text)
        }
    }

    func testMarksKeepTheirOriginals() {
        var removals = Removals()
        func edit(_ old: String, _ new: String) -> String { removals.follow(old, new); return new }
        var text = edit("one two", "[removed] two")
        removals.note("one", at: 0)
        text = edit(text, "[removed] [removed]")
        removals.note("two", at: 1)
        text = edit(text, "So [removed] and [removed]!")
        XCTAssertEqual(removals.originals, ["one", "two"])
        text = edit(text, "So and [removed]!")
        XCTAssertEqual(removals.originals, ["two"])
        _ = edit(text, "Nothing")
        XCTAssertEqual(removals.originals, [])
    }

    /// Remove, Put Back and Backspace in the real text view.
    @MainActor
    func testRemovingInTheMessage() throws {
        let model = Composer()
        let text = MessageTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        _ = text.layoutManager
        text.model = model
        text.string = "password: sunflower-42 fails"
        text.didChangeText()
        // Someone may still be typing it.
        text.setSelectedRange(NSRange(location: 22, length: 0))
        text.marks.typed()
        XCTAssertTrue(text.marks.accessibilityActions.isEmpty)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.marks.refresh()
        func act(_ name: String) throws {
            let action = try XCTUnwrap(text.marks.accessibilityActions.first { $0.name.hasPrefix(name) })
            XCTAssertEqual(action.handler?(), true)
        }
        try act("Remove")
        XCTAssertEqual(model.draft.message, "password: [removed] fails")
        try act("Put Back")
        XCTAssertEqual(model.draft.message, "password: sunflower-42 fails")
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.marks.refresh()
        try act("Keep")
        XCTAssertEqual(model.keptSecrets, ["sunflower-42"])
        XCTAssertTrue(text.marks.accessibilityActions.isEmpty)
        model.keptSecrets = []
        text.marks.refresh()
        try act("Remove")
        text.setSelectedRange(NSRange(location: 19, length: 0))
        text.deleteBackward(nil)
        XCTAssertEqual(text.string, "password:  fails")
    }
}

@MainActor private final class Mail: Taker {
    var opened = [EmailMessage]()
    func questions(about message: EmailMessage) -> [SendQuestion] { [] }
    func open(_ email: EmailMessage) async throws { opened.append(email) }
}
