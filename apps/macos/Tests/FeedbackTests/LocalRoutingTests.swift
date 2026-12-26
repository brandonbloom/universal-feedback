import XCTest
import UFB
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class LocalRoutingTests: XCTestCase {
    private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: DraftStore { DraftStore(directory: scratch.appendingPathComponent("Drafts")) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: scratch)
    }

    @MainActor
    private func start(_ preset: String) async -> Composer {
        let model = Composer()
        model.configureReceiver(port: preset, approval: Approval(arguments: [
            "UFBPort": preset, "UFBApprovalDirectory": scratch.appendingPathComponent("markers").path
        ]))
        await model.restoreDrafts(from: store)
        return model
    }

    @MainActor
    func testCustomChoiceRequiresValidLocalPortAndUnlockedReport() async throws {
        let model = await start("50123")
        XCTAssertEqual(model.presetName, "Codex on this Mac")
        model.useCustomPort("invalid")
        XCTAssertEqual(model.port, "50123")
        model.useCustomPort("50124")
        XCTAssertEqual(model.receiver?.absoluteString, "http://127.0.0.1:50124")
        XCTAssertFalse(model.approvesMessage)
        model.destination = model.receiver
        model.useCustomPort("50125")
        XCTAssertEqual(model.port, "50124")
        await model.flushDraft()
    }

    @MainActor
    func testSavedPortSurvivesPresetChangeAndNewDraftUsesPreset() async throws {
        let model = await start("50123")
        XCTAssertTrue(model.approvesMessage)
        model.draft.message = "First"
        let initial = model.localID
        await model.flushDraft()

        let restarted = await start("50124")
        XCTAssertEqual(restarted.port, "50123")
        XCTAssertFalse(restarted.approvesMessage)
        XCTAssertEqual(restarted.receiverName, "Custom local receiver")
        await restarted.newDraft()
        XCTAssertEqual(restarted.port, "50124")
        XCTAssertTrue(restarted.approvesMessage)
        await restarted.openDraft(initial)
        XCTAssertEqual(restarted.port, "50123")
        restarted.usePreset()
        XCTAssertEqual(restarted.port, "50124")
        XCTAssertTrue(restarted.approvesMessage)
        await restarted.flushDraft()
        XCTAssertEqual(try store.load(initial).port, "50124")
    }

    @MainActor
    func testCustomPortChecksPrivateEvidenceAndRejectsStaleConfirmation() async throws {
        let model = await start("50123")
        let file = scratch.appendingPathComponent("sample.txt")
        try Data("tester@example.invalid".utf8).write(to: file)
        model.draft.title = FeedbackTitle(text: "Example")
        model.draft.message = "See screenshot"
        try model.draft.add([file])
        model.port = "50124"
        let probe = PortProbe()
        await model.sendDraft(connection: probe.connection) { XCTFail() }
        let check = try XCTUnwrap(model.sendChecks)
        XCTAssertEqual(check.missing, .screenshot)
        XCTAssertEqual(check.questions, [.place("http://127.0.0.1:50124"), .missing(.screenshot), .address])
        model.port = "50125"
        await model.sendDraft(connection: probe.connection, confirmed: check) { XCTFail() }
        let next = try XCTUnwrap(model.sendChecks)
        XCTAssertEqual(next.endpoint.port, 50125)
        let requests = await probe.ports
        XCTAssertTrue(requests.isEmpty)
        await model.sendDraft(connection: probe.connection, confirmed: next) { XCTFail() }
        XCTAssertNotNil(model.destination)

        let restarted = await start("50126")
        XCTAssertEqual(restarted.destination?.port, 50125)
        restarted.usePreset()
        XCTAssertEqual(restarted.port, "50125")
        await restarted.sendDraft(connection: probe.connection) { XCTFail() }
        XCTAssertNil(restarted.sendChecks)
        let ports = await probe.ports
        XCTAssertEqual(ports, [50125, 50125])
    }

    @MainActor
    func testStaleConfirmationCannotRedirectToTrustedReceiver() async throws {
        let model = await start("50123")
        model.draft.message = "tester@example.invalid"
        model.draft.title = FeedbackTitle(text: "Sample")
        model.port = "50124"
        let probe = PortProbe()
        await model.sendDraft(connection: probe.connection) { XCTFail() }
        let check = try XCTUnwrap(model.sendChecks)
        model.usePreset()
        await model.sendDraft(connection: probe.connection, confirmed: check) { XCTFail() }
        let ports = await probe.ports
        XCTAssertTrue(ports.isEmpty)
        XCTAssertNil(model.report)
    }

    @MainActor
    func testUnfamiliarReceiverAsksBeforeTakingFiles() async throws {
        let model = await start("50123")
        let file = scratch.appendingPathComponent("sample.txt")
        try Data("Nothing private".utf8).write(to: file)
        model.draft.title = FeedbackTitle(text: "Example")
        model.draft.message = "The list is empty"
        try model.draft.add([file])
        model.port = "50124"
        let probe = PortProbe()
        await model.sendDraft(connection: probe.connection) { XCTFail() }
        // The question names the place. It asks nothing else when nothing else needs a look.
        let check = try XCTUnwrap(model.sendChecks)
        XCTAssertEqual(check.questions, [.place("http://127.0.0.1:50124")])
        var ports = await probe.ports
        XCTAssertTrue(ports.isEmpty)
        // Trusting it goes on now, and asks nothing the next time.
        let settled = try XCTUnwrap(model.answer(check, with: SendAnswers(trusts: true)))
        await model.sendDraft(connection: probe.connection, confirmed: settled) { XCTFail() }
        XCTAssertNil(model.sendChecks)
        ports = await probe.ports
        XCTAssertEqual(ports, [50124])
        model.edit()
        model.draft.message = "Reach me at tester@example.invalid"
        await model.sendDraft(connection: probe.connection) { XCTFail() }
        XCTAssertNil(model.sendChecks)
    }

    @MainActor
    func testChangedToPresetStillChecksSensitiveContentAfterSaving() async throws {
        let model = await start("50123")
        model.port = "50124"
        model.draft.message = "tester@example.invalid"
        model.draft.title = FeedbackTitle(text: "Sample")
        model.usePreset()
        await model.flushDraft()
        let restarted = await start("50123")
        let probe = PortProbe()
        await restarted.sendDraft(connection: probe.connection) { XCTFail() }
        let warning = try XCTUnwrap(restarted.sendChecks)
        XCTAssertEqual(restarted.destinationText, "Codex on this Mac")
        XCTAssertEqual(warning.questions, [.address])
        let ports = await probe.ports
        XCTAssertTrue(ports.isEmpty)
    }
}

private actor PortProbe {
    var ports: [Int] = []

    nonisolated var connection: Connection {
        Connection { request in
            await self.record(try XCTUnwrap(request.url?.port))
            throw URLError(.notConnectedToInternet)
        }
    }

    private func record(_ port: Int) { ports.append(port) }
}

extension LocalRoutingTests {
    @MainActor
    func testReceiverCannotSendFeedbackElsewhere() async throws {
        let model = Composer()
        model.port = "50123"
        model.draft.message = "Sample"
        model.draft.title = FeedbackTitle(text: "Sample")
        let elsewhere = Connection { request in
            XCTAssertEqual(request.httpMethod, "GET")
            return try answer(request, ["send": ["url": "http://127.0.0.1:50124/feedback"]])
        }
        await model.sendDraft(connection: elsewhere) { XCTFail() }
        XCTAssertFalse(model.sent)
        XCTAssertTrue(model.status.contains("somewhere else"))
    }
}

extension LocalRoutingTests {
    @MainActor
    func testMatchedIconFollowsTheAddress() async {
        let model = await start("50123")
        XCTAssertEqual(model.matchedPlugin?.icon, .local)
        model.enterDestination("owner/repo")
        XCTAssertEqual(model.matchedPlugin?.icon, .github)
        XCTAssertNil(model.destinationError(editing: true))
        XCTAssertNil(model.unsendable(editing: true))
        XCTAssertEqual(model.handover, .github)
        model.finishDestination()
        XCTAssertEqual(model.matchedPlugin?.name, "GitHub Issues")
        model.enterDestination("owner/")
        XCTAssertNil(model.matchedPlugin)
        XCTAssertNil(model.destinationError(editing: true))
        XCTAssertEqual(model.destinationError(editing: false), "Unrecognized destination. Check the address or save a copy.")
        XCTAssertNil(model.unsendable(editing: false))
        model.enterDestination("sam@")
        XCTAssertNil(model.matchedPlugin)
        model.enterDestination("sam@example.org")
        XCTAssertEqual(model.matchedPlugin?.icon, .email)
        XCTAssertNil(model.destinationError(editing: false))
        XCTAssertNil(model.unsendable(editing: false))
        model.enterDestination("example.org")
        XCTAssertEqual(model.matchedPlugin?.icon, .website)
        XCTAssertNil(model.handover)
        XCTAssertNotNil(model.unsendable(editing: false))
    }

    @MainActor
    func testRepositoryChoiceIsLocalAndOnlyTheCanonicalURLSurvives() async throws {
        let model = await start("50123")
        model.draft.message = "Example"
        model.enterDestination("https://github.com/Owner/Repo/issues/12?token=private#body")
        XCTAssertNil(model.receiver)
        XCTAssertNil(model.email)
        model.finishDestination()
        XCTAssertEqual(model.destinationText, "owner/repo")
        XCTAssertNil(model.destinationError(editing: false))
        let probe = PortProbe()
        await model.sendDraft(connection: probe.connection) { XCTFail() }
        let requests = await probe.ports
        XCTAssertTrue(requests.isEmpty)
        XCTAssertNil(model.destination)
        let id = model.localID
        await model.flushDraft()
        let saved = try store.load(id)
        XCTAssertEqual(saved.externalURL?.absoluteString, "ufb+github://github.com/owner/repo")
        XCTAssertEqual(saved.email, "")
        let data = try Data(contentsOf: scratch.appendingPathComponent("Drafts/\(id.uuidString)/draft.json"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private"))

        let restored = await start("50124")
        XCTAssertEqual(restored.destinationText, "owner/repo")
        XCTAssertNil(restored.receiver)
        XCTAssertNil(restored.email)
        await restored.newDraft()
        let recent = try XCTUnwrap(restored.destinationSuggestions(for: "repo").first)
        XCTAssertEqual(recent.address, saved.externalURL?.absoluteString)
        restored.enterDestination(try XCTUnwrap(recent.address))
        restored.finishDestination()
        XCTAssertEqual(restored.external?.url, saved.externalURL)
        restored.enterDestination("sam@example.org")
        XCTAssertNil(restored.external)
        XCTAssertEqual(restored.email, "sam@example.org")
        await restored.flushDraft()
    }

    @MainActor
    func testAmbiguousDestinationsHaveNoDefault() async throws {
        let model = await start("50123")
        let address = URL(string: "ufb+alternative://example.org/owner/repo")!
        model.plugins.append(DestinationPlugin(id: "alternative", name: "Alternative", scheme: "ufb+alternative",
                                               patterns: ["owner/repo"]) { text in
            text == "owner/repo" || text == address.absoluteString ? [("owner/repo", address)] : []
        })
        model.enterDestination("owner/repo")
        model.finishDestination()
        XCTAssertNil(model.receiver)
        XCTAssertNil(model.email)
        XCTAssertNil(model.external)
        XCTAssertEqual(model.unfinished, "owner/repo")
        XCTAssertNil(model.matchedPlugin)
        let options = model.destinationSuggestions(for: "owner/repo")
        XCTAssertEqual(options.map(\.title), ["Alternative · owner/repo", "GitHub Issues · owner/repo"])
        XCTAssertNil(model.handover)
        model.enterDestination(try XCTUnwrap(options.last?.address))
        model.finishDestination()
        XCTAssertEqual(model.external?.pluginID, "github")
        XCTAssertNil(model.receiver)
        await model.flushDraft()
    }

    @MainActor
    func testSecurityRepositoryIsExcludedFromSuggestions() async throws {
        let model = await start("50123")
        model.draft.message = "Sample"
        model.markSecurity(true)
        model.enterDestination("owner/repo")
        model.finishDestination()
        XCTAssertTrue(model.canFindSecurity)
        // A security problem never becomes an issue.
        XCTAssertNil(model.handover)
        XCTAssertFalse(model.canSend)
        await model.handOver { XCTFail() }
        await model.newDraft()
        XCTAssertTrue(model.destinationSuggestions(for: "repo").isEmpty)
    }
}
