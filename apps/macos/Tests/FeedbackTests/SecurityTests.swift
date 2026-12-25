import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class SecurityTests: XCTestCase {
    /// Answers each path, and 404 for the rest.
    private func site(_ files: [String: String]) -> Connection {
        Connection { request in
            let url = try XCTUnwrap(request.url)
            let text = files[url.path]
            let response = HTTPURLResponse(url: url, statusCode: text == nil ? 404 : 200, httpVersion: nil, headerFields: nil)
            return (Data((text ?? "").utf8), try XCTUnwrap(response))
        }
    }

    @MainActor private func marked(_ destination: String) -> Composer {
        let model = Composer()
        model.configureReceiver(port: "50123", approval: nil)
        model.draft.message = "Anyone can open my drafts."
        model.enterDestination(destination)
        model.markSecurity(true)
        return model
    }

    @MainActor func testSiteContactReplacesTheWebsite() async throws {
        let model = marked("example.org")
        XCTAssertNil(model.securityRoute)
        XCTAssertTrue(model.canFindSecurity)
        await model.findSecurity(using: site(["/.well-known/security.txt": "Contact: mailto:security@example.org"]))
        XCTAssertEqual(model.email, "security@example.org")
        XCTAssertEqual(model.securityRoute?.message, "This goes to security@example.org, from the site’s security.txt.")
        XCTAssertEqual(try model.draft.review().report.fields["security"], "yes")

        // Another address is the person’s own choice.
        model.enterDestination("sam@example.org")
        XCTAssertEqual(model.securityRoute, .chosen("sam@example.org"))
        model.enterDestination("security@example.org")
        model.markSecurity(false)
        XCTAssertNil(model.email)
        XCTAssertEqual(model.destinationText, "example.org")
        XCTAssertNil(try model.draft.review().report.fields["security"])
    }

    @MainActor func testPageAndMissingContactCannotBeSent() async throws {
        let model = marked("https://github.com/example/board")
        await model.findSecurity(using: site([:]))
        XCTAssertEqual(model.securityRoute?.page?.absoluteString, "https://github.com/example/board/security")
        XCTAssertNil(model.email)
        XCTAssertNil(model.receiver)
        XCTAssertNil(model.destinationError(editing: false))

        model.enterDestination("example.org")
        XCTAssertNil(model.securityRoute)
        await model.findSecurity(using: site(["/.well-known/ufb.json": #"{"email": "all@example.org", "visibility": "public"}"#]))
        XCTAssertEqual(model.securityRoute, SecurityRoute.none)
        XCTAssertNil(model.email)
    }

    @MainActor func testLocalReceiverStaysTheChoice() {
        let model = marked("Local feedback")
        XCTAssertEqual(model.securityRoute, .chosen("Local feedback"))
        XCTAssertFalse(model.canFindSecurity)
        model.markSecurity(false)
        XCTAssertEqual(model.receiver, LocalReceiver.endpoint(port: "50123"))
    }

    func testPrivateSiteIsTheLastResort() async throws {
        let described = #"{"send": {"url": "/feedback"}, "visibility": "private"}"#
        let usual = try await SecurityRoute.find("example.org", using: site(["/.well-known/ufb.json": described]))
        XCTAssertEqual(usual, .usual)
        let named = try await SecurityRoute.find("example.org", using: site([
            "/.well-known/ufb.json": #"{"email": "all@example.org", "security": "security@example.org"}"#]))
        XCTAssertEqual(named.email, "security@example.org")
    }

    @MainActor func testMarkSurvivesSavingAndStaysOutOfHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = marked("sam@example.org")
        model.draft.from = "Night shift"
        let store = DraftStore(directory: folder.appendingPathComponent("Drafts"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try store.save(model.draft, id: model.localID, port: "50123", email: model.email)
        let saved = try store.load(model.localID).draft
        XCTAssertTrue(saved.security)
        XCTAssertEqual(saved.from, "Night shift")
        XCTAssertEqual(saved.id, model.draft.id)

        let history = RecentFeedback(directory: folder)
        history.install(in: NSMenu(), composer: model, actions: DraftActions())
        model.didSend?(try model.draft.review(), nil)
        XCTAssertTrue(history.entries.isEmpty)
        model.markSecurity(false)
        model.didSend?(try model.draft.review(), nil)
        XCTAssertEqual(history.entries.count, 1)
    }
}
