import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

/// A sign-in as the Keychain holds it.
func sampleSignIn(resource: String, seconds: TimeInterval = 900, person: String? = nil, refresh: String? = "again") throws -> SignIn {
    var token: [String: Any] = ["access": "one", "expires": Date().addingTimeInterval(seconds).timeIntervalSinceReferenceDate]
    token["refresh"] = refresh
    var value: [String: Any] = ["id": UUID().uuidString, "resource": resource, "clientID": "sample",
                                "tokenAddress": "https://login.example.org/token", "token": token]
    value["person"] = person
    return try JSONDecoder().decode(SignIn.self, from: JSONSerialization.data(withJSONObject: value))
}

final class Memory { var items: [UUID: SignIn] = [:] }

extension SignInVault {
    static func memory(_ memory: Memory = Memory()) -> SignInVault {
        SignInVault(load: { Array(memory.items.values) }, save: { memory.items[$0.id] = $0 }, delete: { memory.items[$0] = nil })
    }
}

/// Counts requests and gives each the same answer.
private actor Login {
    private(set) var count = 0
    let status: Int
    init(status: Int = 200) { self.status = status }

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        count += 1
        try await Task.sleep(for: .milliseconds(20))
        return try answer(request, ["access_token": "new", "token_type": "Bearer", "expires_in": 900], status: status)
    }

    nonisolated var connection: Connection { Connection { try await self.perform($0) } }
}

@MainActor final class SignInTests: XCTestCase {
    private let site: Site = {
        var site = Site()
        site.send = Site.Destination(url: URL(string: "https://feedback.example.net/feedback")!)
        return site
    }()

    func testOneAccountForEachReceiver() throws {
        let memory = Memory()
        let signIns = SignIns(vault: .memory(memory), connection: Login().connection)
        let first = try sampleSignIn(resource: "https://feedback.example.net/")
        let second = try sampleSignIn(resource: "https://feedback.example.net/")
        let alice = try sampleSignIn(resource: "https://feedback.example.net/alice/")
        for signIn in [first, second, alice] { try signIns.add(signIn) }
        XCTAssertEqual(Set(memory.items.keys), [second.id, alice.id])
        XCTAssertEqual(signIns.find(for: URL(string: "https://feedback.example.net/feedback")!)?.id, second.id)
        XCTAssertEqual(signIns.find(for: URL(string: "https://feedback.example.net/alice/x")!)?.id, alice.id)
        XCTAssertNil(signIns.find(for: URL(string: "https://example.net/")!))
        signIns.signOut(second.id)
        XCTAssertEqual(SignIns(vault: .memory(memory)).all.map(\.id), [alice.id])
    }

    func testRenewsOnceAndForgetsWhatEnded() async throws {
        let memory = Memory(), login = Login()
        let signIns = SignIns(vault: .memory(memory), connection: login.connection)
        let old = try sampleSignIn(resource: "https://feedback.example.net/", seconds: 10, person: "sam@example.org")
        try signIns.add(old)
        async let one = signIns.current(old.id)
        async let two = signIns.current(old.id)
        let both = try await [one, two]
        XCTAssertEqual(both[0], both[1])
        XCTAssertEqual(both[0].person, "sam@example.org")
        XCTAssertFalse(both[0].expires(within: 60))
        XCTAssertEqual(memory.items[old.id], both[0])
        _ = try await signIns.current(old.id)
        let count = await login.count
        XCTAssertEqual(count, 1)

        let ending = SignIns(vault: .memory(memory), connection: Login(status: 400).connection)
        do {
            _ = try await ending.current(old.id, renewing: true)
            XCTFail("Renewed")
        } catch SignInError.ended {}
        XCTAssertTrue(ending.all.isEmpty)
        XCTAssertTrue(memory.items.isEmpty)
    }

    func testRefusalBringsTheDraftBack() async throws {
        let draft = Report(message: "Sample", destination: "https://example.net")
        for status in [401, 403] {
            var latest = draft
            do {
                try await draft.send(to: site, using: Login(status: status).connection) { latest = $0 }
                XCTFail("Sent")
            } catch let refusal as RefusedReport { XCTAssertEqual(refusal.status, status) }
            XCTAssertNil(latest.frozen)
            XCTAssertEqual(try latest.written().id, try draft.written().id)
        }
    }

    func testRetryKeepsItsSender() async throws {
        let draft = Report(message: "Sample", destination: "https://example.net")
        let sam = SentAs(signIn: UUID(), name: "sam@example.org"), kai = SentAs(signIn: UUID(), name: "kai@example.org")
        var latest = draft
        do {
            try await draft.send(to: site, using: Connection { _ in throw URLError(.timedOut) }, as: sam) { latest = $0 }
        } catch URLError.timedOut {}
        XCTAssertEqual(latest.sentAs, sam)
        XCTAssertFalse(try latest.written().markdown.contains("sam@"))
        for other in [nil, kai] {
            do {
                try await latest.send(to: site, using: Login().connection, as: other) { _ in XCTFail("Changed sender") }
                XCTFail("Sent as someone else")
            } catch Issue.sender {}
        }
        // After a refusal there is nothing to store twice.
        do { try await latest.send(to: site, using: Login(status: 401).connection, as: sam) { latest = $0 } } catch is RefusedReport {}
        XCTAssertNotNil(latest.frozen)
        latest = try JSONDecoder().decode(Report.self, from: JSONEncoder().encode(latest))
        try await latest.send(to: site, using: Login().connection, as: kai) { latest = $0 }
        XCTAssertTrue(latest.delivered)
        XCTAssertEqual(latest.sentAs, kai)
    }

    func testFrom() throws {
        var report = Report(message: "Sample", destination: "sam@example.org")
        let saved = DraftSnapshot(report)
        XCTAssertNil(try report.written().fields["from"])
        report.from = Sender.name(typed: " Night\n shift ")
        XCTAssertTrue(saved.risksLosingEdits(in: report))
        XCTAssertEqual(try report.written().fields["from"], "Night shift")
        report.signed = false
        XCTAssertEqual(try XCTUnwrap(report.handedMessage()).body, "Sample\n\nFrom: Night shift")
        XCTAssertNil(Sender.name(typed: "  "))
        XCTAssertEqual(Sender.name(typed: "ANONYMOUS"), Sender.anonymous)
    }

    func testFromKeepsItsPromise() {
        let sam = Sender.Known(name: "sam@example.org", icon: Sender.account)
        XCTAssertEqual(Sender(known: sam, name: "Night shift").text, "sam@example.org, as Night shift")
        XCTAssertEqual(Sender().text, "No name")
        XCTAssertFalse(Sender(name: Sender.anonymous).brokenPromise)
        XCTAssertTrue(Sender(known: sam, name: Sender.anonymous).brokenPromise)
        XCTAssertTrue(Sender(name: Sender.anonymous, alwaysKnown: true).brokenPromise)
    }
}
