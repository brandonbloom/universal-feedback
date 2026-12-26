import UFB
import XCTest
@testable @_spi(Apps) import UFBUI

@MainActor final class FormTests: XCTestCase {
    private var file: URL!

    override func setUp() async throws {
        file = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "Draft.plist")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    private func model(visibility: Site.Visibility? = nil, screenshot: Data? = nil, send: SendFeedback? = nil) -> FormModel {
        FormModel(details: ["app": "Little List", "version": "2.4"], screenshot: screenshot,
                  options: FormOptions(visibility: visibility, send: send), store: FormStore(file),
                  titles: TitleSuggestions { _ in nil })
    }

    /// Answers what the test says, and keeps what arrived.
    private final class Receiver {
        var reports = [Report]()
        var answers: [Result<Delivery, Error>]
        init(_ answers: Result<Delivery, Error>...) { self.answers = answers }
        func send(_ report: Report) async throws -> Delivery {
            reports.append(report)
            return try answers.removeFirst().get()
        }
    }

    func testSendsWhatThePersonWroteAndForgetsTheDraft() async throws {
        let receiver = Receiver(.success(Delivery(ref: "#45")))
        let form = model(send: receiver.send)
        XCTAssertFalse(form.isReady)
        form.draft.message = "The list stops loading."
        await form.save()
        XCTAssertEqual(FormStore(file).load()?.message, "The list stops loading.")
        await form.submit()
        XCTAssertEqual(form.sent, "Feedback #45 sent")
        XCTAssertEqual(receiver.reports.first?.message, "The list stops loading.")
        XCTAssertEqual(receiver.reports.first?.fields, ["app": "Little List", "version": "2.4"])
        await form.save()
        XCTAssertNil(FormStore(file).load(), "A late save must not bring back what was sent")
    }

    func testARetryIsTheSameReportUntilSomethingChanges() async throws {
        let receiver = Receiver(.failure(URLError(.timedOut)), .success(Delivery(missing: ["artifacts/a.txt"])),
                                .failure(URLError(.notConnectedToInternet)), .success(Delivery()))
        let form = model(send: receiver.send)
        form.draft.message = "It broke"
        await form.submit()
        XCTAssertEqual(form.problem, "Couldn’t send.")
        // A field writes its value again when it loses focus.
        form.draft.subject = FeedbackTitle(text: "")
        form.draft.files = form.draft.files
        XCTAssertTrue(form.draft.tried)
        // The app can quit in between.
        let again = model(send: receiver.send)
        await again.submit()
        XCTAssertEqual(again.problem, "Couldn’t send.")
        again.draft.message += " again"
        XCTAssertNil(again.problem)
        XCTAssertFalse(again.draft.tried)
        await again.submit()
        XCTAssertEqual(again.problem, "This device is offline.")
        await again.submit()
        XCTAssertEqual(again.sent, "Feedback sent")
        let ids = receiver.reports.map(\.id)
        XCTAssertEqual(ids[0], ids[1])
        XCTAssertNotEqual(ids[1], ids[2])
        XCTAssertEqual(ids[2], ids[3])
    }

    func testAnAppCanSayWhySendingFailed() async throws {
        struct Full: LocalizedError { let errorDescription: String? = "The folder is full." }
        let form = model(send: Receiver(.failure(Full())).send)
        form.draft.message = "It broke"
        await form.submit()
        XCTAssertEqual(form.problem, "The folder is full.")
    }

    func testAppDetailsCanBeLeftOut() async throws {
        let receiver = Receiver(.success(Delivery()))
        let form = model(send: receiver.send)
        form.draft.message = "Hello"
        form.draft.from = "Sam"
        form.draft.includesDetails = false
        await form.submit()
        XCTAssertEqual(receiver.reports.first?.fields, ["from": "Sam"])
    }

    func testTheSuggestedScreenshotGoesAlongOnlyOnceAdded() async throws {
        let form = model(screenshot: sampleScreenshot())
        XCTAssertTrue(form.offersScreenshot)
        form.draft.message = "Look"
        let without = try await form.draft.outgoing()
        XCTAssertTrue(without.files.isEmpty)
        form.dismissScreenshot()
        XCTAssertFalse(form.offersScreenshot)
        form.addScreenshot()
        XCTAssertNil(form.screenshot)
        let with = try await form.draft.outgoing()
        XCTAssertEqual(with.files.values.map { $0 }, [sampleScreenshot()])
        XCTAssertTrue(form.draft.document.contains(form.draft.files[0].id))
        await form.save()
        XCTAssertFalse(model(screenshot: sampleScreenshot()).offersScreenshot, "One is in the draft already")
    }

    func testAsksOnceAboutAPasswordAndAMissingPicture() async throws {
        let receiver = Receiver(.success(Delivery()))
        let form = model(send: receiver.send)
        form.draft.message = "See screenshot. My password: plum-42-sky fails."
        await form.submit()
        XCTAssertEqual(form.questions, [.missing(.screenshot), .secret("plum-42-sky")])
        XCTAssertTrue(receiver.reports.isEmpty)
        await form.submit(SendAnswers())
        XCTAssertEqual(receiver.reports.first?.message, "See screenshot. My password: [removed] fails.")
        XCTAssertNil(form.questions)
    }

    func testAPublicFormSaysSoAndAsks() async throws {
        let receiver = Receiver(.success(Delivery()))
        let form = model(visibility: .public, send: receiver.send)
        XCTAssertEqual(form.notice, "Anyone can read this report.")
        form.draft.message = "Write to sam@example.org"
        await form.submit()
        XCTAssertEqual(form.questions, [.site(.public, to: nil), .address])
        form.questions = nil
        await form.submit()
        XCTAssertEqual(form.questions?.count, 2, "Going back to the draft remembers nothing")
        await form.submit(SendAnswers())
        XCTAssertEqual(receiver.reports.count, 1)
    }

    func testPhotosLeaveWithoutTheirLocation() async throws {
        let source = CGImageSourceCreateWithData(sampleScreenshot() as CFData, nil)!, data = NSMutableData()
        let target = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        let place: [CFString: Any] = [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N",
                                      kCGImagePropertyGPSLongitude: 40.25, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImageFromSource(target, source, 0, [kCGImagePropertyGPSDictionary: place] as CFDictionary)
        CGImageDestinationFinalize(target)
        let form = model()
        var draft = form.draft
        try draft.attach(data as Data, name: "Photo.jpg", type: "image/jpeg")
        form.add(draft.files)
        let clean = try await form.draft.outgoing()
        XCTAssertFalse(try PhotoLocation.isIn(XCTUnwrap(clean.files.values.first)))
        XCTAssertEqual(clean.id, form.draft.id)
        form.draft.keepsLocation = [form.draft.files[0].id: true]
        let kept = try await form.draft.outgoing()
        XCTAssertEqual(kept.files.values.first, data as Data)
    }

    func testTheSavedDraftForgetsSecretsAndExpires() async throws {
        let store = FormStore(file)
        var draft = FormDraft(details: ["app": "Little List"])
        draft.message = "My password: plum-42-sky fails."
        draft.removeSecret("plum-42-sky")
        try draft.attach(Data([1, 2]), name: "a.bin", type: "application/octet-stream")
        try await store.save(draft)
        XCTAssertNil(try Data(contentsOf: file).range(of: Data("plum-42-sky".utf8)))
        let saved = try XCTUnwrap(store.load())
        XCTAssertEqual(saved.message, draft.message)
        XCTAssertEqual(saved.files.map(\.bytes), [Data([1, 2])])
        XCTAssertEqual(saved.id, draft.id)
        XCTAssertNil(store.load(now: Date() + FormStore.lifetime + 60))
        XCTAssertNil(store.load())
    }

    func testAnEmptyFormLeavesNothingBehind() async throws {
        let form = model(screenshot: sampleScreenshot())
        await form.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testWithoutAReceiverItSaves() async throws {
        let form = model()
        XCTAssertTrue(form.saves)
        form.draft.message = "Hello"
        let copy = await form.copy()
        XCTAssertEqual(copy?.bundle.prefix(2), Data("PK".utf8))
    }
}
