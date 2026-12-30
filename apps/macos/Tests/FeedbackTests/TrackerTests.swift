import CryptoKit
import DeviceCheck
import XCTest
@_spi(Apps) import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> Int { lock.withLock { count += 1; return count } }
}

final class TrackerTests: XCTestCase {
    private static let suite = "TrackerTests"
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: DraftStore { DraftStore(directory: scratch.appendingPathComponent("Drafts")) }

    override func setUp() { UserDefaults(suiteName: Self.suite)!.removePersistentDomain(forName: Self.suite) }
    override func tearDown() {
        setUp()
        try? FileManager.default.removeItem(at: scratch)
    }

    /// A tracker at feedback.example.org that takes reports from devices it has confirmed.
    private actor Receiver {
        private(set) var requests: [URLRequest] = []
        var sendsTo = "https://feedback.example.org/device/feedback"
        var refuses = false, offline = false
        var person: String?
        func set(refuses: Bool = false, offline: Bool = false, person: String? = nil) {
            (self.refuses, self.offline, self.person) = (refuses, offline, person)
        }
        func send(to address: String) { sendsTo = address }
        var paths: [String] { requests.map { "\($0.httpMethod ?? "") \($0.url!.path)" } }

        func reply(to request: URLRequest) throws -> (Data, HTTPURLResponse) {
            requests.append(request)
            let path = request.url!.path
            let known = request.value(forHTTPHeaderField: "Authorization") == "Bearer some.token"
            switch path {
            case "/device/challenge": return try answer(request, ["challenge": "words"])
            case "/device/keys": return try answer(request, [:], status: refuses ? 403 : 200)
            case "/device/token":
                return try answer(request, ["access_token": "some.token", "token_type": "Bearer", "expires_in": 900,
                                            "reporter": "device"].merging(person.map { ["person": $0] } ?? [:]) { $1 })
            case _ where !known: return try answer(request, [:], status: 401)
            case "/device/.well-known/ufb.json": return try answer(request, ["send": ["url": sendsTo]])
            case "/device/link": return try answer(request, ["url": "https://feedback.example.org/link?code=1"])
            case "/device/reports/1": return try answer(request, ["report": "1", "received": "2026-12-27T00:00:00Z", "status": "Received"])
            default:
                if offline { throw URLError(.networkConnectionLost) }
                return try answer(request, ["ref": "#1", "report": "/device/reports/1"], status: 201)
            }
        }
    }

    private func tracker(_ receiver: Receiver, supported: Bool = true) throws -> Tracker {
        let service = AppProof.Service(generateKey: { "key" }, attest: { $1 }, sign: { $1 })
        return try XCTUnwrap(Tracker("https://feedback.example.org/device/", service: { supported ? service : nil }, patience: 0,
                                     connection: Connection { try await receiver.reply(to: $0) }, defaults: Self.suite))
    }

    @MainActor private func start(_ tracker: Tracker) async -> Composer {
        let model = Composer()
        model.configure(tracker)
        await model.restoreDrafts(from: store)
        return model
    }

    @MainActor private func write(_ model: Composer) {
        model.draft.title = FeedbackTitle(text: "Example")
        model.draft.message = "The list is empty"
    }

    func testItWaitsUntilTheSystemKnowsTheApp() async throws {
        guard #available(macOS 27, *) else { throw XCTSkip("Older systems never do") }
        let receiver = Receiver(), asked = Counter()
        let service = AppProof.Service(generateKey: { "key" }, attest: { $1 }, sign: { $1 })
        let tracker = try XCTUnwrap(Tracker("https://feedback.example.org/device/", service: { asked.next() < 2 ? nil : service }, patience: 3,
                                            connection: Connection { try await receiver.reply(to: $0) }, defaults: Self.suite))
        _ = try await tracker.linkPage()
    }

    func testOnlyAWholeHTTPSFolderIsATracker() {
        for address in [nil, "", "feedback.example.org/", "http://feedback.example.org/", "https://feedback.example.org/device",
                        "https://me@feedback.example.org/", "https://feedback.example.org/?a=/"] {
            XCTAssertNil(Tracker(address, service: { nil }), address ?? "nil")
        }
        XCTAssertEqual(Tracker("https://feedback.example.org/device/", service: { nil })?.name, "feedback.example.org")
    }

    @MainActor func testNewDraftsGoToTheTracker() async throws {
        let receiver = Receiver(), tracker = try tracker(receiver), model = await start(tracker)
        XCTAssertEqual(model.destinationText, "feedback.example.org")
        XCTAssertEqual(model.matchedPlugin?.icon, .household)
        XCTAssertEqual(model.sender.text, "This Mac")
        XCTAssertTrue(model.sender.alwaysKnown)
        write(model)
        var delivery: Delivery?
        model.didSend = { delivery = $1 }
        await model.sendDraft(connection: tracker.connection) {}
        XCTAssertNil(model.sendChecks)
        let report = try XCTUnwrap(delivery?.report)
        XCTAssertTrue(model.follows(report))
        let paths = await receiver.paths
        XCTAssertEqual(paths, ["GET /device/challenge", "POST /device/keys", "GET /device/challenge", "POST /device/token",
                               "GET /device/.well-known/ufb.json", "POST /device/feedback"])
        XCTAssertEqual(model.choices.destinations.map(\.address), ["feedback.example.org"])
        XCTAssertEqual(model.destinationSuggestions(for: nil).map(\.title), ["feedback.example.org"])
        let status = try await tracker.connection.report(report).status
        XCTAssertEqual(status, "Received")
    }

    @MainActor func testAnotherDestinationAndBack() async throws {
        let model = await start(try tracker(Receiver()))
        write(model)
        model.enterDestination("sam@example.org")
        XCTAssertEqual(model.email, "sam@example.org")
        XCTAssertNil(model.receiver)
        XCTAssertEqual(model.sender.known, .email)
        model.enterDestination("127.0.0.1:50124")
        XCTAssertEqual(model.receiver?.port, 50124)
        XCTAssertNil(model.trackerSender)
        model.enterDestination("https://feedback.example.org/tracker")
        XCTAssertNil(model.receiver)
        model.finishDestination()
        XCTAssertEqual(model.receiver, model.tracker?.resource)
        await model.flushDraft()
        let restarted = await start(try tracker(Receiver()))
        XCTAssertEqual(restarted.draft.message, "The list is empty")
        XCTAssertEqual(restarted.receiver, restarted.tracker?.resource)
    }

    @MainActor func testADraftForAPortKeepsIt() async throws {
        let old = Composer()
        old.configureReceiver(port: "50123", approval: nil)
        await old.restoreDrafts(from: store)
        write(old)
        await old.flushDraft()
        let model = await start(try tracker(Receiver()))
        XCTAssertEqual(model.receiver?.port, 50123)
        await model.newDraft()
        XCTAssertEqual(model.receiver, model.tracker?.resource)
    }

    @MainActor func testARefusedAppSendsNothingAndKeepsTheDraft() async throws {
        let receiver = Receiver()
        await receiver.set(refuses: true)
        for tracker in [try tracker(receiver), try tracker(receiver, supported: false)] {
            let model = await start(tracker)
            write(model)
            await model.sendDraft(connection: tracker.connection) { XCTFail() }
            XCTAssertNil(model.destination)
            XCTAssertNil(model.report)
            XCTAssertFalse(model.sent)
            XCTAssertTrue(model.status.contains("this copy of the app") || model.status.contains("This copy of the app"), model.status)
            await model.flushDraft()
            XCTAssertFalse(try XCTUnwrap(store.entries().first).retry)
        }
        let paths = await receiver.paths
        XCTAssertFalse(paths.contains("POST /device/feedback"))
    }

    @MainActor func testAnUnconfirmedReportGoesAgainUnchangedAfterARestart() async throws {
        let receiver = Receiver(), first = try tracker(receiver), model = await start(first)
        await receiver.set(offline: true)
        write(model)
        await model.sendDraft(connection: first.connection) { XCTFail() }
        XCTAssertEqual(model.destination, first.resource)
        await receiver.set()
        let second = try tracker(receiver), restarted = await start(second)
        XCTAssertEqual(restarted.destination, second.resource)
        XCTAssertEqual(restarted.receiverName, "feedback.example.org")
        await restarted.sendDraft(connection: second.connection) {}
        let bodies = await receiver.requests.filter { $0.url!.path == "/device/feedback" }.map(\.httpBody)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(bodies.first, bodies.last)
    }

    @MainActor func testTheReportStaysInTheTracker() async throws {
        let receiver = Receiver(), tracker = try tracker(receiver), model = await start(tracker)
        await receiver.send(to: "https://feedback.example.org/feedback")
        write(model)
        await model.sendDraft(connection: tracker.connection) { XCTFail() }
        XCTAssertFalse(model.sent)
        XCTAssertTrue(model.status.contains("somewhere else"))
        _ = try? await tracker.connection.perform(URLRequest(url: URL(string: "https://feedback.example.org/other")!))
        let last = await receiver.requests.last
        XCTAssertNil(last?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertFalse(model.follows(URL(string: "https://feedback.example.org/reports/1")!))
    }

    @MainActor func testAnswersGoToTheReport() async throws {
        let receiver = Receiver(), tracker = try tracker(receiver), model = await start(tracker)
        let address = try XCTUnwrap(URL(string: "https://feedback.example.org/device/reports/1"))
        let opened = await model.openAnswer(to: Question(report: UUID(), address: address, title: "Example", text: ""), in: store)
        XCTAssertTrue(opened)
        model.draft.message = "Still empty"
        await model.sendDraft(connection: tracker.connection) {}
        let last = await receiver.requests.last
        XCTAssertEqual(last?.url, address)
        XCTAssertEqual(last?.httpMethod, "POST")
        let elsewhere = Question(report: UUID(), address: URL(string: "https://example.org/reports/1")!, title: "", text: "")
        let refused = await model.openAnswer(to: elsewhere, in: store)
        XCTAssertFalse(refused)
    }

    @MainActor func testLinkingThisMac() async throws {
        let receiver = Receiver(), tracker = try tracker(receiver), model = await start(tracker)
        XCTAssertTrue(model.canLink)
        let page = try await tracker.linkPage()
        XCTAssertEqual(page.absoluteString, "https://feedback.example.org/link?code=1")
        await receiver.set(person: "sam")
        model.linking = true
        await model.finishLinking()
        XCTAssertFalse(model.linking)
        XCTAssertFalse(model.canLink)
        XCTAssertEqual(model.sender.text, "Your account")
    }

    @MainActor func testNoAnonymousReports() async throws {
        let receiver = Receiver(), tracker = try tracker(receiver), model = await start(tracker)
        write(model)
        model.draft.from = Sender.anonymous
        await model.sendDraft(connection: tracker.connection) { XCTFail() }
        XCTAssertEqual(model.status, Sender.brokenPromiseNote)
        let requests = await receiver.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testCommandsSendAndReadWithoutTheComposer() async throws {
        let receiver = Receiver(), tracker = try tracker(receiver)
        let place = try FeedbackCommand.Place("the tracker", tracker: { _ in tracker })
        let file = scratch.appendingPathComponent("notes.txt")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try Data("Sample".utf8).write(to: file)
        let sent = try await FeedbackCommand(.send, ["--subject", "Example", "--message", "The list is empty", file.path]).run(at: place)
        let address = try XCTUnwrap(sent["report"] as? String)
        XCTAssertEqual(address, "https://feedback.example.org/device/reports/1")
        let request = await receiver.requests.last
        XCTAssertEqual(request?.url?.path, "/device/feedback")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Content-Type"), "application/zip")
        let again = try await FeedbackCommand(.send, ["--id", XCTUnwrap(sent["id"] as? String), "--subject", "Example",
                                                      "--message", "The list is empty", file.path]).run(at: place)
        XCTAssertEqual(again["id"] as? String, sent["id"] as? String)
        let repeated = await receiver.requests.last
        XCTAssertEqual(repeated?.httpBody, request?.httpBody)
        let read = try await FeedbackCommand(.read, [address]).run(at: place)
        XCTAssertEqual(read["status"] as? String, "Received")
        _ = try await FeedbackCommand(.reply, ["--message", "Still empty", address]).run(at: place)
        let last = await receiver.requests.last
        XCTAssertEqual(last?.httpMethod, "POST")
        XCTAssertEqual(last?.url?.absoluteString, address)
        do {
            _ = try await FeedbackCommand(.read, ["https://example.org/reports/1"]).run(at: place)
            XCTFail("Read from another place")
        } catch {}
    }

    func testCommandArguments() throws {
        for (name, arguments) in [(FeedbackCommand.Name.send, ["--message"]), (.send, ["--nonsense", "x"]), (.send, ["--version", "1"]),
                                  (.read, []), (.reply, ["--message", "x"]), (.reports, ["x"])] {
            XCTAssertThrowsError(try FeedbackCommand(name, arguments), "\(name) \(arguments)")
        }
        XCTAssertEqual(try FeedbackCommand(.send, ["--message", "-", "--", "-odd.txt"]).values, ["-odd.txt"])
        let mixed = try FeedbackCommand(.send, ["a.txt", "--message=x=y", "b.txt", "-subject", "Example"])
        XCTAssertEqual(mixed.values, ["a.txt", "b.txt"])
        XCTAssertEqual(mixed.options, ["message": "x=y", "subject": "Example"])
        XCTAssertEqual(try FeedbackCommand.Place("57704").endpoint.absoluteString, "http://127.0.0.1:57704")
        XCTAssertThrowsError(try FeedbackCommand.Place("example.org"))
        let job = scratch.appendingPathComponent("job.plist")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": ["Feedback", "-UFBTracker", "https://feedback.example.org/device/"]],
                                           format: .xml, options: 0).write(to: job)
        XCTAssertEqual(FeedbackCommand.installedPlace(job), "https://feedback.example.org/device/")
    }
}
