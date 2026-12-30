import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class EmailTests: XCTestCase {
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: scratch) }

    private func file(_ name: String, _ text: String = "Sample") throws -> URL {
        let folder = scratch.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testSignatureFollowsSettingsUnlessTheDraftDiffers() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        var draft = Draft(message: "Sample")
        XCTAssertEqual(draft.signature(defaults), EmailMessage.mention)
        defaults.set(" Night shift\n", forKey: Signature.textKey)
        XCTAssertEqual(draft.signature(defaults), "Night shift")
        defaults.set(false, forKey: Signature.usualKey)
        XCTAssertNil(draft.signature(defaults))
        let id = draft.id
        draft.signed = true
        XCTAssertEqual(draft.signature(defaults), "Night shift")
        XCTAssertEqual(draft.id, id, "The signature isn’t part of the report.")
        defaults.set(" ", forKey: Signature.textKey)
        XCTAssertNil(draft.signature(defaults))

        let store = DraftStore(directory: scratch.appendingPathComponent("Drafts")), saved = UUID()
        draft.signed = false
        try store.save(draft, id: saved, port: "8787", email: "sam@example.org")
        XCTAssertEqual(try store.load(saved).draft.signed, false)
    }

    private func email(_ draft: Draft, mention: Bool = false) throws -> EmailMessage {
        let report = try draft.review()
        return EmailMessage(to: "sam@example.org", draft: report.draft, fields: report.report.fields,
                            signature: mention ? EmailMessage.mention : nil)
    }

    func testAddresses() {
        XCTAssertEqual(EmailMessage.address(" sam+ufb@mail.example.org\n"), "sam+ufb@mail.example.org")
        XCTAssertEqual(EmailMessage.address("mailto:sam@example.org"), "sam@example.org")
        for value in ["", "sam", "sam@example", "Sam <sam@example.org>", "a@b.org, c@d.org", "a@b.org?bcc=c@d.org",
                      "a@b.org\nBcc: c@d.org", "https://example.org", ".sam@example.org"] {
            XCTAssertNil(EmailMessage.address(value), value)
        }
    }

    @MainActor func testFromSaysWhatTheReaderLearns() async throws {
        let model = Composer()
        model.draft.message = "Sample"
        let id = model.draft.id
        model.draft.from = "Night shift"
        XCTAssertNotEqual(model.draft.id, id)
        XCTAssertEqual(model.sender.text, "Night shift")
        XCTAssertTrue(try email(model.draft).body.hasSuffix("From: Night shift"))
        model.email = "sam@example.org"
        XCTAssertEqual(model.sender.text, "Your email address, as Night shift")

        let app = FakeMail()
        model.takers[.email] = app
        model.draft.from = Sender.anonymous
        await model.handOver {}
        XCTAssertEqual(model.status, Sender.brokenPromiseNote)
        XCTAssertTrue(app.opened.isEmpty)
        model.email = nil
        XCTAssertFalse(model.sender.brokenPromise)
    }

    func testReadsLikeAnOrdinaryEmail() throws {
        var draft = Draft()
        draft.message = "I opened the board."
        try draft.add([file("Before.png"), file("before.png"), file("notes.txt")])
        draft.place(draft.files[0], at: nil)
        draft.setText("Then it went blank.", after: draft.files[0].id)
        draft.app = SelectedApp(name: "Corkboard", version: "2.1")
        draft.notes = [FileNote(file: draft.files[0].id, comment: "Cut off", x: 0.1, y: 0.1),
                       FileNote(file: draft.files[1].id, comment: "Fine here", x: 0.5, y: 0.5)]
        let message = try email(draft, mention: true)
        XCTAssertEqual(message.body, """
            I opened the board.

            [Before.png]

            Then it went blank.

            Before.png, near the top left: Cut off
            before (2).png, near the middle: Fine here

            App: Corkboard
            Version: 2.1

            Sent with UFB: https://ufb.brandonbloom.name/
            """)
        XCTAssertEqual(message.files.map(\.name), ["Before.png", "before (2).png", "notes.txt"])
        XCTAssertEqual(message.subject, "I opened the board.")
        let plain = try email(draft)
        XCTAssertFalse((plain.body + plain.subject).localizedCaseInsensitiveContains("ufb"))
        XCTAssertFalse(plain.body.localizedCaseInsensitiveContains("feedback"))
    }

    func testSubjectAndFilesAlone() throws {
        var draft = Draft()
        try draft.add([file("clip.mov")])
        XCTAssertEqual(try email(draft).subject, "Feedback")
        XCTAssertEqual(try email(draft).body, "")
        draft.message = "\n" + Array(repeating: "word", count: 40).joined(separator: " ") + "\nmore"
        XCTAssertTrue(try email(draft).subject.hasPrefix("word word"))
        XCTAssertTrue(try email(draft).subject.hasSuffix("…"))
        XCTAssertLessThanOrEqual(try email(draft).subject.count, 61)
        draft.title = FeedbackTitle(text: "Chosen")
        XCTAssertEqual(try email(draft).subject, "Chosen")
    }

    func testRecordingTimes() throws {
        var draft = Draft()
        try draft.add([file("clip.mov")])
        let id = draft.files[0].id
        draft.notes = [FileNote(file: id, comment: "Freezes", startMS: 72_500),
                       FileNote(file: id, comment: "Silent", startMS: 1000, endMS: 65_000)]
        XCTAssertEqual(try email(draft).body, "clip.mov, at 1:12.500: Freezes\nclip.mov, 0:01 to 1:05: Silent")
    }

    func testLinkKeepsTextInsideItsFields() throws {
        let draft = Draft(message: "50% & more?\nÜber #1 +1")
        let link = try XCTUnwrap(email(draft).link)
        XCTAssertEqual(link.absoluteString, "mailto:sam@example.org?subject=50%25%20%26%20more%3F" +
            "&body=50%25%20%26%20more%3F%0D%0A%C3%9Cber%20%231%20%2B1")
    }

    func testFilesForMailApps() throws {
        var draft = Draft()
        try draft.add([file("notes.txt", "Exact bytes")])
        let root = scratch.appendingPathComponent("Email")
        let urls = try email(draft).writeFiles(in: root)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["notes.txt"])
        XCTAssertEqual(try String(contentsOf: urls[0], encoding: .utf8), "Exact bytes")
        let folder = urls[0].deletingLastPathComponent()
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: -100_000)],
                                              ofItemAtPath: folder.path)
        let next = try email(draft).writeFiles(in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: next[0].path))
    }

    @MainActor
    func testOpeningTheEmailCountsAsSentAndClosesTheDraft() async throws {
        let store = DraftStore(directory: scratch.appendingPathComponent("Drafts"))
        let model = Composer()
        let mail = FakeMail()
        model.takers[.email] = mail
        model.configureReceiver(port: "50123", approval: nil)
        await model.restoreDrafts(from: store)
        var sent = [ReviewedDraft]()
        var address: String?
        model.didSend = { [weak model] reviewed, _ in sent.append(reviewed); address = model?.email }
        model.draft.title = FeedbackTitle(text: "Filters")
        model.draft.message = "Search loses filters"
        model.useEmail("not an address")
        XCTAssertNil(model.email)
        model.useEmail("sam@example.org")
        XCTAssertNil(model.receiver)
        // Without a mail app, nothing is sent and the draft stays.
        mail.problem = Problem("This Mac has no mail app to open.")
        await model.handOver { XCTFail() }
        XCTAssertEqual(model.status, "This Mac has no mail app to open.")
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(model.draft.message, "Search loses filters")
        mail.problem = nil

        let id = model.localID
        await model.flushDraft()
        XCTAssertEqual(try store.load(id).email, "sam@example.org")
        await model.newDraft()
        XCTAssertNil(model.email)
        XCTAssertEqual(model.port, "50123")
        await model.openDraft(id)
        XCTAssertEqual(model.email, "sam@example.org")
        var closed = false
        await model.handOver { closed = true }
        XCTAssertTrue(closed)
        XCTAssertEqual(mail.opened.map(\.to), ["sam@example.org"])
        XCTAssertEqual(sent.map(\.draft.message), ["Search loses filters"])
        XCTAssertFalse(model.hasDraft)
        XCTAssertNil(model.email)
        XCTAssertEqual(address, "sam@example.org")
        XCTAssertTrue(try store.entries().isEmpty)
    }

    @MainActor
    func testSaysWhichFilesToAttachBeforeClosing() async throws {
        let model = Composer()
        let mail = FakeMail()
        mail.takesFiles = false
        model.takers[.email] = mail
        model.draft.title = FeedbackTitle(text: "Sample")
        model.draft.message = "The list is empty"
        let log = scratch.appendingPathComponent("log.txt")
        try Data("line".utf8).write(to: log)
        try model.draft.add([log])
        model.useEmail("sam@example.org")
        await model.handOver { XCTFail() }
        let checks = try XCTUnwrap(model.sendChecks)
        XCTAssertEqual(checks.questions, [.unattached(["log.txt"])])
        XCTAssertTrue(mail.opened.isEmpty)
        var closed = false
        await model.handOver(confirmed: checks) { closed = true }
        XCTAssertTrue(closed)
        XCTAssertEqual(mail.opened.map(\.to), ["sam@example.org"])
    }

    @MainActor
    func testTypingADestination() async throws {
        let store = DraftStore(directory: scratch.appendingPathComponent("Drafts"))
        let model = Composer()
        model.configureReceiver(port: "50123", approval: nil)
        model.choices = .remembering(["sam@example.org", "alex@example.org"])
        await model.restoreDrafts(from: store)
        XCTAssertEqual(model.destinationText, "Local feedback")
        XCTAssertEqual(model.destinationSuggestions(for: nil).map(\.title), ["Local feedback", "sam@example.org", "alex@example.org"])
        XCTAssertEqual(model.destinationSuggestions(for: nil).map(\.chosen), [true, false, false])
        // The best match comes first, and a finished address offers only longer ones.
        XCTAssertEqual(model.destinationSuggestions(for: "a").map(\.title), ["alex@example.org", "Local feedback", "sam@example.org"])
        XCTAssertEqual(model.destinationSuggestions(for: "SAM@example.org").map(\.title), [])
        XCTAssertEqual(model.destinationSuggestions(for: "sam@example.or").first?.rest(after: "Sam@example.or"), "g")

        // An unfinished address must not leave the last destination in place.
        model.draft.message = "Sample"
        model.enterDestination("sam@exam")
        XCTAssertNil(model.receiver)
        XCTAssertNil(model.email)
        XCTAssertEqual(model.destinationText, "sam@exam")
        XCTAssertEqual(model.destinationSuggestions(for: "sam@exam").map(\.title), ["sam@example.org"])
        let id = model.localID
        await model.flushDraft()
        XCTAssertEqual(try store.load(id).email, "")
        await model.newDraft()
        XCTAssertNotNil(model.receiver)
        await model.openDraft(id)
        XCTAssertNil(model.receiver)
        XCTAssertEqual(model.destinationText, "")

        model.enterDestination("mailto:sam@example.org")
        XCTAssertEqual(model.email, "sam@example.org")
        XCTAssertEqual(model.destinationSuggestions(for: nil).count, 3)
        model.enterDestination("Alex Doe <alex@example.org>")
        XCTAssertEqual(model.destinationText, "alex@example.org")
        model.enterDestination("sam@example.org, alex@example.org")
        XCTAssertNil(model.email)
        XCTAssertEqual(model.destinationError(editing: false), "Send to one email address at a time.")
        model.enterDestination("")
        XCTAssertNil(model.email)
        XCTAssertNil(model.receiver)
        model.enterDestination("local FEEDBACK")
        XCTAssertEqual(model.port, "50123")
        XCTAssertEqual(model.destinationText, "Local feedback")
        model.enterDestination("127.0.0.1:50124")
        XCTAssertEqual(model.receiver?.port, 50124)
        XCTAssertEqual(model.destinationText, "127.0.0.1:50124")
        model.enterDestination("https://example.org")
        XCTAssertNil(model.receiver)

        // A long history must not run past the window. Typing still finds every address.
        model.choices = .remembering((1...20).map { "person\($0)@example.org" })
        model.enterDestination("")
        XCTAssertEqual(model.destinationSuggestions(for: "").count, 8)
        XCTAssertEqual(model.destinationSuggestions(for: "person20").map(\.title), ["person20@example.org"])
    }

    @MainActor
    func testChecksMissingScreenshotAndCredentialsButNotAddresses() async throws {
        let model = Composer()
        let mail = FakeMail()
        model.takers[.email] = mail
        model.draft.title = FeedbackTitle(text: "Sample")
        model.draft.message = "Reply to tester@example.invalid"
        model.useEmail("sam@example.org")
        await model.handOver {}
        XCTAssertNil(model.sendChecks)
        XCTAssertEqual(mail.opened.count, 1)
        // The last draft is gone, so start another.
        model.draft.title = FeedbackTitle(text: "Sample")
        model.draft.message = "See screenshot"
        model.useEmail("sam@example.org")
        await model.handOver {}
        let checks = try XCTUnwrap(model.sendChecks)
        XCTAssertEqual(checks.missing, .screenshot)
        XCTAssertEqual(mail.opened.count, 1)
        model.useEmail("alex@example.org")
        await model.handOver(confirmed: checks) {}
        XCTAssertEqual(mail.opened.count, 1)
        await model.handOver(confirmed: model.sendChecks) {}
        XCTAssertEqual(mail.opened.map(\.to), ["sam@example.org", "alex@example.org"])
        model.draft.title = FeedbackTitle(text: "Sample")
        model.useEmail("sam@example.org")
        model.draft.message = "Authorization: Bearer abcdefghijklmnopqrstuvwxyz123456"
        await model.handOver {}
        XCTAssertEqual(model.sendChecks?.questions, [.secret("abcdefghijklmnopqrstuvwxyz123456")])
        XCTAssertEqual(model.choices.destinations.map(\.name), ["alex@example.org", "sam@example.org"])
    }
}

@MainActor private final class FakeMail: Taker {
    var opened = [EmailMessage]()
    var takesFiles = true
    var problem: Problem?
    func questions(about email: EmailMessage) -> [SendQuestion] {
        takesFiles || email.files.isEmpty ? [] : [.unattached(email.files.map(\.name))]
    }
    func open(_ email: EmailMessage) throws {
        if let problem { throw problem }
        opened.append(email)
    }
}
