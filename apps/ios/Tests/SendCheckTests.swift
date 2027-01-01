import UFB
import XCTest
@testable import UFBApp
@testable @_spi(Apps) import UFBUI

@MainActor final class SendCheckTests: XCTestCase {
    private let home = URL(string: "https://board.example")!

    private func place(_ visibility: Site.Visibility?, send: String = "https://board.example/feedback", at origin: URL? = nil) -> SendPlace {
        var site = Site()
        site.visibility = visibility
        site.send = Site.Destination(url: URL(string: send)!)
        return SendPlace(name: "board.example", origin: origin ?? home, site: site)
    }

    override func setUp() async throws { useSampleTracker() }
    override func tearDown() async throws { forgetTrackers() }

    func testWhoCanReadItIsPartOfThePlace() throws {
        let keys = [place(.private), place(.public), place(nil), place(.public, send: "https://other.example/in")].map(\.key)
        XCTAssertEqual(keys, ["https://board.example#private", "https://board.example#public", "https://board.example",
                              "https://board.example?to=other.example#public"])
        let choices = Choices()
        for key in keys { choices.record(key, name: "board.example") }
        for key in keys {
            let known = try XCTUnwrap(choices[key])
            XCTAssertEqual(known.place?.key, key)
            XCTAssertEqual(known.address, "board.example")
            XCTAssertEqual(known.destination, "https://board.example")
            XCTAssertEqual(known.icon, .website)
        }
        XCTAssertEqual(choices[keys[3]]?.place?.forwards, "other.example")
        let tracker = place(nil, at: sampleTracker.origin)
        XCTAssertEqual(tracker.key, sampleTracker.origin.absoluteString + "#private")
        XCTAssertFalse(tracker.takesTrust)
        choices.record(tracker.key, name: sampleTracker.title)
        XCTAssertEqual(choices[tracker.key]?.icon, .household)
    }

    func testAsksOnceAboutWhoCanRead() throws {
        let choices = Choices()
        let report = Report(message: "Write to person@example.org", destination: home.absoluteString)
        XCTAssertEqual(try report.questions(for: place(.private), choices: choices), [])
        XCTAssertEqual(try report.questions(for: place(nil), choices: choices), [.site(nil, to: nil), .address])
        let open = place(.public)
        let questions = try report.questions(for: open, choices: choices)
        XCTAssertEqual(questions, [.site(.public, to: nil), .address])
        var draft = report, answers = SendAnswers()
        answers.trusts = true
        draft.answer(questions, with: answers, for: open, choices: choices)
        XCTAssertEqual(try draft.questions(for: open, choices: choices), [])
        // The same site with other readers, or sending elsewhere, is a new place.
        XCTAssertEqual(try draft.questions(for: place(nil), choices: choices), [.site(nil, to: nil), .address])
        XCTAssertEqual(try draft.questions(for: place(.private, send: "https://other.example/in"), choices: choices),
                       [.site(.private, to: "other.example")])
        // The report is already there, so its readers are no news.
        XCTAssertEqual(try report.questions(for: place(nil), choices: choices, following: true), [.address])
        XCTAssertEqual(try report.questions(for: SendPlace(email: "sam@example.org"), choices: choices, megabytes: 24), [.size(megabytes: 24)])
    }

    func testAMissingScreenshotIsAskedBeforeTheFirstSendOnly() throws {
        let choices = Choices(), place = place(.private)
        var report = Report(message: "See screenshot", destination: home.absoluteString)
        XCTAssertEqual(try report.questions(for: place, choices: choices), [.missing(.screenshot)])
        try report.attach(sampleScreenshot(), name: "Results.png", type: "image/png")
        XCTAssertEqual(try report.questions(for: place, choices: choices), [])
        report.files.removeAll()
        report.frozen = try report.sentCopy()
        XCTAssertEqual(try report.questions(for: place, choices: choices), [])
    }

    func testPasswordsAreRemovedKeptAndPutBack() throws {
        let choices = Choices(), place = place(.private)
        var report = Report(message: "password: plum-42-sky and token: grape-17-sea", destination: home.absoluteString)
        report.subject = FeedbackTitle(text: "plum-42-sky fails")
        let questions = try report.questions(for: place, choices: choices)
        XCTAssertEqual(questions, [.secret("plum-42-sky"), .secret("grape-17-sea")])
        var answers = SendAnswers()
        answers.keptSecrets = ["grape-17-sea"]
        report.answer(questions, with: answers, for: place, choices: choices)
        XCTAssertEqual(report.message, "password: [removed] and token: grape-17-sea")
        XCTAssertEqual(report.subject?.text, "[removed] fails")
        XCTAssertEqual(try report.questions(for: place, choices: choices), [])
        XCTAssertEqual(report.original(at: 10, after: nil), "plum-42-sky")
        report.message = "My " + report.message
        XCTAssertEqual(report.original(at: 13, after: nil), "plum-42-sky")
        // The value never reaches the saved draft.
        let saved = try JSONEncoder().encode(report)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("plum-42-sky"))
        XCTAssertNil(try JSONDecoder().decode(Report.self, from: saved).original(at: 13, after: nil))
    }

    func testPhotosLeaveWithoutTheirLocation() async throws {
        let choices = Choices(), place = place(.private)
        var report = Report(message: "Look", destination: home.absoluteString)
        try report.attach(Samples.photo, name: "IMG_1.png", type: "image/png")
        report.place(report.files[0], at: nil)
        let photo = report.files[0]
        XCTAssertTrue(PhotoLocation.isIn(photo))
        let clean = try await report.outgoing(.never), again = try await report.outgoing(.never)
        XCTAssertFalse(PhotoLocation.isIn(clean.files[0].bytes))
        XCTAssertTrue(clean.document.contains(clean.files[0].id))
        XCTAssertEqual(try clean.written().id, try report.written().id)
        XCTAssertEqual(try clean.written().archive(), try again.written().archive())
        XCTAssertEqual(report.files[0].bytes, photo.bytes)
        let kept = try await report.outgoing(.always)
        XCTAssertEqual(kept.files[0].id, photo.id)

        choices.setUsual(.ask, for: .location)
        let questions = try report.questions(for: place, choices: choices)
        XCTAssertEqual(questions, [.locations(["IMG_1.png"])])
        var answers = SendAnswers()
        answers.includesLocations = true
        answers.remembered = [.location]
        report.answer(questions, with: answers, for: place, choices: choices)
        XCTAssertEqual(choices.rule(.location, for: place.key), .always)
        XCTAssertEqual(try report.questions(for: place, choices: choices), [])
        let sent = try await report.outgoing(.never)
        XCTAssertEqual(sent.files[0].id, photo.id)
    }

    func testARefusedReportKeepsItsPhoto() async throws {
        var report = Report(message: "Look", destination: home.absoluteString)
        try report.attach(Samples.photo, name: "IMG_1.png", type: "image/png")
        var site = Site()
        site.send = Site.Destination(url: home.appending(path: "feedback"))
        let refusing = Connection { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!)
        }
        var updates = [Report]()
        do {
            try await report.outgoing(.never).send(to: site, using: refusing) { updates.append($0) }
            XCTFail("The receiver refused it")
        } catch is RefusedReport {}
        // The editor keeps its own draft for an update like the last one.
        XCTAssertNotNil(updates.first?.frozen)
        XCTAssertNil(updates.last?.frozen)
    }
}
