import CryptoKit
import DeviceCheck
import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

private let deviceReporter = String(repeating: "a", count: 64)
private let personReporter = String(repeating: "b", count: 64)

/// A tracker that knows some keys, and Apple’s service on one device.
private actor Tracker {
    var known: Set<String> = []
    var lost: Set<String> = []
    var person: String?
    var refusal: Int?
    private(set) var made = 0
    private(set) var paths: [String] = []

    func refuse(_ status: Int?) { refusal = status }
    func link() { person = personReporter }
    func forget() { known = [] }
    func loseKeys() { lost = known }

    func makeKey() -> String { made += 1; return "key\(made)" }

    func sign(_ key: String, _ hash: Data) throws -> Data {
        if lost.contains(key) { throw DCError(.invalidKey) }
        return hash
    }

    func reply(to request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let path = request.url!.path
        paths.append(path)
        if let refusal { return try answer(request, [:], status: refusal) }
        if path == "/device/challenge" { return try answer(request, ["challenge": "words"]) }
        let sent = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(sent["proof"], Data(SHA256.hash(data: Data("words".utf8))).base64EncodedString())
        let key = try XCTUnwrap(sent["key"])
        if path == "/device/keys" {
            known.insert(key)
            return try answer(request, [:], status: 200)
        }
        guard known.contains(key) else { return try answer(request, [:], status: 404) }
        var session: [String: Any] = ["access_token": "some.token", "token_type": "Bearer", "expires_in": 900,
                                      "reporter": deviceReporter]
        session["person"] = person
        return try answer(request, session)
    }
}

final class DeviceAccessTests: XCTestCase {
    private var store: UserDefaults!

    override func setUp() {
        store = UserDefaults(suiteName: name)
        store.removePersistentDomain(forName: name)
    }

    override func tearDown() { store.removePersistentDomain(forName: name) }

    private func access(_ tracker: Tracker) -> DeviceAccess {
        let apple = AppProof.Service(generateKey: { await tracker.makeKey() },
                                     attest: { try await tracker.sign($0, $1) }, sign: { try await tracker.sign($0, $1) })
        return DeviceAccess(service: apple, connection: Connection { try await tracker.reply(to: $0) }, defaults: name)
    }

    @MainActor func testDeviceIsConfirmedOnceAndReused() async throws {
        let tracker = Tracker()
        let session = HouseholdSession(device: access(tracker))
        XCTAssertFalse(session.needsSignIn)
        async let first: Void = session.connect()
        async let second: Void = session.connect()
        _ = try await (first, second)
        XCTAssertEqual(session.account?.reporter, deviceReporter)
        var paths = await tracker.paths
        XCTAssertEqual(paths, ["/device/challenge", "/device/keys", "/device/challenge", "/device/token"])

        try await HouseholdSession(device: access(tracker)).connect()
        paths = await tracker.paths
        XCTAssertEqual(paths.suffix(2), ["/device/challenge", "/device/token"])
        let made = await tracker.made
        XCTAssertEqual(made, 1)
    }

    @MainActor func testLostKeyIsReplaced() async throws {
        let tracker = Tracker()
        _ = try await access(tracker).open()
        await tracker.forget()
        _ = try await access(tracker).open()
        await tracker.loseKeys()
        _ = try await access(tracker).open()
        let made = await tracker.made
        XCTAssertEqual(made, 3)
        XCTAssertEqual(store.string(forKey: DeviceAccess.keyName), "key3")
    }

    @MainActor func testRefusalAsksForSignInAndTroubleDoesNot() async throws {
        let tracker = Tracker()
        let session = HouseholdSession(device: access(tracker), signIns: SignIns(vault: .memory()))
        await tracker.refuse(503)
        do { try await session.connect(); XCTFail("Connected") } catch Issue.unconfirmed {}
        XCTAssertFalse(session.needsSignIn)
        // Cloudflare answers with its sign-in page until the tracker lets devices in.
        await tracker.refuse(302)
        do { try await session.connect(); XCTFail("Connected") } catch Issue.signedOut {}
        XCTAssertTrue(session.needsSignIn)
        XCTAssertTrue(HouseholdSession(device: nil, signIns: SignIns(vault: .memory())).needsSignIn)
    }

    @MainActor func testLinkingKeepsEarlierReports() async throws {
        let tracker = Tracker()
        let session = HouseholdSession(device: access(tracker))
        try await session.connect()
        XCTAssertEqual(session.sender?.name, "This device")
        XCTAssertEqual(session.account?.owns(personReporter), false)
        await tracker.link()
        try await session.connect(renewing: true)
        for reporter in [deviceReporter, personReporter] { XCTAssertEqual(session.account?.owns(reporter), true) }
        XCTAssertEqual(session.account?.owns(String(repeating: "c", count: 64)), false)
        XCTAssertEqual(session.account?.owns(nil), false)
        // From says so before the next launch asks the tracker again.
        XCTAssertEqual(HouseholdSession(device: access(tracker), signIns: SignIns(vault: .memory())).sender?.name, "Your Fulbloom account")
    }

    func testDeviceUsesItsPartOfTheTracker() throws {
        let access = try XCTUnwrap(HouseholdAccess(deviceToken: "a.b-c_1", seconds: 60))
        XCTAssertTrue(access.onDevice)
        let file = "https://feedback.fulbloom.com/device/reports/1/files/attachments%2Fa.png"
        let request = try access.authorized(URLRequest(url: XCTUnwrap(URL(string: file))))
        XCTAssertEqual(request.url?.absoluteString, file)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a.b-c_1")
        for other in ["https://example.org/device/feedback", "https://feedback.fulbloom.com/feedback",
                      "https://feedback.fulbloom.com/device/tracker"] {
            XCTAssertThrowsError(try access.authorized(URLRequest(url: XCTUnwrap(URL(string: other)))))
        }
        XCTAssertNil(HouseholdAccess(deviceToken: "a\r\nb", seconds: 60))
        XCTAssertNil(HouseholdAccess(deviceToken: "", seconds: 60))
    }

    func testDeviceReadsItsOwnDescription() async throws {
        let access = try XCTUnwrap(HouseholdAccess(deviceToken: "token", seconds: 60))
        let site = try await access.site(using: Connection { request in
            XCTAssertEqual(request.url?.path, "/device/.well-known/ufb.json")
            return try answer(request, ["send": ["url": "https://feedback.fulbloom.com/device/feedback"]])
        })
        XCTAssertEqual(site.send?.url.path, "/device/feedback")
        // An older version may have started this delivery at the other address.
        XCTAssertTrue(Household.sameInbox(URL(string: "https://feedback.fulbloom.com/feedback"), try XCTUnwrap(site.send?.url)))
        for other in ["https://feedback.fulbloom.com/devicefeedback", "https://example.org/device/feedback"] {
            XCTAssertFalse(Household.sameInbox(URL(string: other), try XCTUnwrap(site.send?.url)))
        }
    }

    func testLinkGoesOnlyToTheTracker() async throws {
        let access = try XCTUnwrap(HouseholdAccess(deviceToken: "token", seconds: 60))
        let good = "https://feedback.fulbloom.com/link?code=a.b"
        let url = try await access.link(using: Connection { try answer($0, ["url": good]) })
        XCTAssertEqual(url.absoluteString, good)
        for bad in ["https://example.org/link?code=a", "https://feedback.fulbloom.com/tracker"] {
            do {
                _ = try await access.link(using: Connection { try answer($0, ["url": bad]) })
                XCTFail(bad)
            } catch Issue.unconfirmed {}
        }
    }
}
