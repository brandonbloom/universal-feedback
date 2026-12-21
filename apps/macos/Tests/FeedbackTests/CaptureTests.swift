import AppKit
import ScreenCaptureKit
import XCTest
import UFB
@testable import Feedback

final class CaptureTests: XCTestCase {
    private func screenshot() throws -> Evidence {
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32))
        return try Evidence(image: XCTUnwrap(image.representation(using: .png, properties: [:])), name: "Test")
    }

    @MainActor
    private func waitFor(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(predicate())
    }

    @MainActor
    func testFreshDraftPreflightsButResumeSkipsAndDeniedDoesNotPrompt() async throws {
        let model = Composer()
        model.suggestForFreshDraft { false }
        XCTAssertTrue(model.capture.needsPermission)
        XCTAssertFalse(model.capture.preparing)
        model.capture.requestAccess { false }
        XCTAssertTrue(model.capture.needsPermission)
        model.capture.requestAccess { true }
        XCTAssertFalse(model.capture.needsPermission)
        XCTAssertNil(model.capture.suggestion)
        model.draft.message = "Saved"
        model.suggestForFreshDraft { XCTFail("Never check permission on resume"); return false }
        model.reset()
        model.busy = true
        model.suggestForFreshDraft { XCTFail("Draft restoration in progress"); return false }
    }

    @MainActor
    func testSuggestionRequiresPermissionAndExplicitAttachment() async throws {
        let model = Composer()
        model.draft.message = "Test"
        let file = try screenshot()
        model.capture.suggest(target: .current(1), permitted: { false }) { _ in
            XCTFail("No source lookup without prior access")
            return file
        }
        await Task.yield()
        XCTAssertNil(model.capture.suggestion)
        XCTAssertNotNil(model.capture.notice)
        model.capture.suggest(target: .current(1), permitted: { true }) { _ in file }
        try await waitFor { model.capture.suggestion != nil }
        XCTAssertTrue(try model.draft.review().manifest.artifacts.isEmpty)
        model.capture.dismissSuggestion()
        XCTAssertNil(model.capture.suggestion)
        model.capture.suggest(target: .current(1), permitted: { true }) { _ in file }
        try await waitFor { model.capture.suggestion != nil }
        XCTAssertThrowsError(try model.exportDraft(confirming: nil))
        XCTAssertEqual(try model.exportDraft(confirming: file.id).files.map(\.id), [file.id])
        XCTAssertTrue(model.draft.files.isEmpty)
        model.capture.excludeSuggestion(from: model)
        XCTAssertTrue(try model.exportDraft(confirming: nil).files.isEmpty)
        model.capture.addSuggestion(to: model)
        model.capture.addSuggestion(to: model)
        XCTAssertEqual(model.draft.files.count, 1)
        model.capture.excludeSuggestion(from: model)
        XCTAssertTrue(model.draft.files.isEmpty)
        model.capture.addSuggestion(to: model)
        XCTAssertNil(model.capture.automatic)
        XCTAssertEqual(model.draft.files.map(\.bytes), [file.bytes])
        model.reset()
        XCTAssertTrue(model.draft.files.isEmpty)
    }

    @MainActor
    func testExplicitNewDraftRefreshesSuggestionButResetDoesNot() async throws {
        let model = Composer()
        let original = try screenshot()
        let fresh = try screenshot()
        model.capture.suggest(target: .current(1), permitted: { true }) { _ in original }
        try await waitFor { model.capture.suggestion?.id == original.id }
        var requests = 0
        model.didStartDraft = { [weak model] in
            XCTAssertFalse(model?.busy ?? true)
            requests += 1
            model?.capture.suggest(target: .current(1), permitted: { true }) { _ in fresh }
        }
        await model.newDraft()
        try await waitFor { model.capture.suggestion?.id == fresh.id }
        XCTAssertTrue(model.draft.files.isEmpty)
        model.reset()
        XCTAssertNil(model.capture.suggestion)
        XCTAssertEqual(requests, 1)
    }

    @MainActor
    func testQuickScreenshotPreservesDraftAndSkipsAutomaticCapture() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DraftStore(directory: directory)
        let model = Composer()
        model.configureReceiver(port: "57704", approval: nil)
        let waiting = await model.quickScreenshot { XCTFail("No capture before drafts load"); return [] }
        XCTAssertTrue(waiting)
        XCTAssertTrue(model.status.contains("storage"))
        await model.restoreDrafts(from: store)
        model.didStartDraft = { XCTFail("Duplicate screenshot") }
        model.draft.message = "Keep this"
        model.port = "50123"
        let original = model.localID
        let cancelled = await model.quickScreenshot { throw CancellationError() }
        XCTAssertFalse(cancelled)
        XCTAssertEqual(model.localID, original)
        let denied = await model.quickScreenshot { throw Problem("Screen recording denied") }
        XCTAssertTrue(denied)
        XCTAssertEqual(model.status, "Screen recording denied")
        XCTAssertEqual(model.localID, original)
        let shot = try screenshot()
        let present = await model.quickScreenshot { [shot] }
        XCTAssertTrue(present)
        XCTAssertNotEqual(model.localID, original)
        XCTAssertEqual(model.port, "57704")
        XCTAssertEqual(model.draft.files.map(\.id), [shot.id])
        XCTAssertNil(model.capture.suggestion)
        XCTAssertNil(model.destination)
        XCTAssertNil(model.report)
        XCTAssertEqual(try store.load(original).draft.message, "Keep this")
        XCTAssertEqual(try store.load(original).port, "50123")
        await model.flushDraft()
        XCTAssertEqual(try store.load(model.localID).draft.files.first?.bytes, shot.bytes)
    }

    @MainActor
    func testSeparateCapturePreservesPendingScreenshotUntilExplicitChoice() async throws {
        let model = Composer()
        model.configureReceiver(port: "57704", approval: nil)
        let suggested = try screenshot()
        let selected = try screenshot()
        model.capture.suggest(target: .current(1), permitted: { true }) { _ in suggested }
        try await waitFor { model.capture.suggestion != nil }

        model.capture.perform(model: model) { [selected] }
        model.capture.cancel()
        try await waitFor { !model.capture.active }
        XCTAssertTrue(model.draft.files.isEmpty)
        XCTAssertEqual(model.capture.suggestion?.id, suggested.id)

        model.capture.perform(model: model) { [selected] }
        try await waitFor { !model.capture.active }
        await model.sendDraft(transport: NoCaptureTransport()) { XCTFail() }
        XCTAssertEqual(model.sendChecks?.pendingScreenshot, true)
        XCTAssertEqual(model.draft.files.map(\.id), [selected.id])
        model.sendChecks = nil
        model.capture.addSuggestion(to: model)
        XCTAssertEqual(model.draft.files.map(\.id), [selected.id, suggested.id])
    }

    @MainActor
    func testPendingScreenshotCombinesChecksAndConfirmedSendIncludesIt() async throws {
        let model = Composer()
        model.configureReceiver(port: "57704", approval: nil)
        model.draft.message = "Search results repeat."
        model.draft.title = FeedbackTitle(text: "Repeated results", generated: true)
        model.suggestion = "Optional app"
        let file = try screenshot()
        model.capture.suggest(target: .current(1), permitted: { true }) { _ in file }
        try await waitFor { model.capture.suggestion != nil }

        await model.sendDraft(transport: NoCaptureTransport()) { XCTFail() }
        let pending = try XCTUnwrap(model.sendChecks)
        XCTAssertNil(pending.missing)
        XCTAssertTrue(pending.pendingScreenshot)
        XCTAssertNil(model.report)
        model.sendChecks = nil
        XCTAssertEqual(model.capture.suggestion?.id, file.id)

        model.draft.message = "See attached video."
        model.draft.title = FeedbackTitle(text: "Repeated results", generated: true)
        await model.sendDraft(transport: NoCaptureTransport()) { XCTFail() }
        let combined = try XCTUnwrap(model.sendChecks)
        XCTAssertEqual(combined.missing, .video)
        XCTAssertTrue(combined.pendingScreenshot)
        XCTAssertTrue(combined.message.contains(MissingAttachment.video.rawValue))
        XCTAssertTrue(combined.message.contains("suggested screenshot"))
        await model.sendDraft(transport: OfflineCaptureTransport(), confirmed: model.sendChecks) { XCTFail() }
        XCTAssertNil(model.sendChecks)
        XCTAssertNil(model.capture.suggestion)
        let manifest = try XCTUnwrap(model.report?.manifest)
        XCTAssertEqual(manifest.artifacts.map(\.id), [file.id])
        XCTAssertNil(manifest.app)
        XCTAssertEqual(manifest.subjectSource, "generated")
        await model.sendDraft(transport: OfflineCaptureTransport()) { XCTFail() }
        XCTAssertNil(model.sendChecks)
        XCTAssertEqual(model.report?.manifest.id, manifest.id)
    }

    @MainActor
    func testOldConsentCannotSendAnotherScreenshot() async throws {
        let model = Composer()
        model.configureReceiver(port: "57704", approval: nil)
        model.draft.message = "See screenshot"
        let first = try screenshot()
        let second = try screenshot()
        model.capture.suggest(target: .current(1), permitted: { true }) { _ in first }
        try await waitFor { model.capture.automatic != nil }
        await model.sendDraft(transport: NoCaptureTransport()) { XCTFail() }
        let old = try XCTUnwrap(model.sendChecks)
        XCTAssertNil(old.missing)
        XCTAssertTrue(model.draft.files.isEmpty)
        model.capture.suggest(target: .current(1), permitted: { true }) { _ in second }
        try await waitFor { model.capture.automatic != nil }
        await model.sendDraft(transport: NoCaptureTransport(), confirmed: old) { XCTFail() }
        XCTAssertNil(model.report)
        XCTAssertEqual(model.sendChecks?.screenshotID, second.id)
        XCTAssertThrowsError(try model.exportDraft(confirming: first.id))
        model.capture.reset()
        XCTAssertNil(model.capture.suggestion)
    }

    @MainActor
    func testResolvedScreenshotAndGeneratedTitleNeedNoExtraCheck() async throws {
        for include in [true, false] {
            let model = Composer()
            model.configureReceiver(port: "57704", approval: nil)
            model.draft.message = include ? "See screenshot." : "Search results repeat."
            model.draft.title = FeedbackTitle(text: "Repeated results", generated: true)
            model.suggestion = "Optional app"
            let file = try screenshot()
            model.capture.suggest(target: .current(1), permitted: { true }) { _ in file }
            try await waitFor { model.capture.suggestion != nil }
            if include { model.capture.addSuggestion(to: model) }
            else { model.capture.excludeSuggestion(from: model) }
            await model.sendDraft(transport: OfflineCaptureTransport()) { XCTFail() }
            XCTAssertNil(model.sendChecks)
            let manifest = try XCTUnwrap(model.report?.manifest)
            XCTAssertEqual(manifest.artifacts.map(\.id), include ? [file.id] : [])
            XCTAssertNil(manifest.app)
            XCTAssertEqual(manifest.subjectSource, "generated")
        }
    }

    @MainActor
    func testCancellationPreventsLateResultsAndSending() async throws {
        let model = Composer()
        model.configureReceiver(port: "57704", approval: nil)
        model.draft.message = "Example"
        let file = try screenshot()
        var started = false
        model.capture.perform(model: model) {
            started = true
            try? await Task.sleep(for: .seconds(5))
            return [file]
        }
        try await waitFor { started }
        await model.sendDraft(transport: NoCaptureTransport()) { XCTFail("Capture in progress") }
        XCTAssertNil(model.report)
        model.reset()
        try await waitFor { !model.capture.active }
        XCTAssertTrue(model.draft.files.isEmpty)
        XCTAssertEqual(model.status, "")
        model.capture.perform(model: model) { [file] }
        try await waitFor { !model.capture.active }
        XCTAssertEqual(model.draft.files.map(\.id), [file.id])
    }

    func testBatchCaptureIsAtomicAndBounded() throws {
        var draft = Draft()
        XCTAssertEqual(try draft.captureLimit(count: 1), 64 << 20)
        XCTAssertThrowsError(try draft.addCaptured([]))
        try draft.addCaptured((0..<15).map { _ in try screenshot() })
        XCTAssertThrowsError(try draft.addCaptured([screenshot(), screenshot()]))
        XCTAssertEqual(draft.files.count, 15)
    }

    func testVideoSettingsAndScratchDirectory() throws {
        let settings = try ScreenCapture.configuration(size: CGSize(width: 3840, height: 2160), scale: 2, video: true)
        XCTAssertEqual(settings.width, 1920)
        XCTAssertEqual(settings.height, 1080)
        XCTAssertFalse(settings.capturesAudio)
        if #available(macOS 15, *) { XCTAssertFalse(settings.captureMicrophone) }
        XCTAssertThrowsError(try ScreenCapture.configuration(size: .zero, scale: 1, video: true))
        var directory: CaptureDirectory? = try CaptureDirectory()
        let url = try XCTUnwrap(directory?.url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
        try Data([9]).write(to: url.appendingPathComponent("sample.mp4"))
        directory = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}

private struct NoCaptureTransport: Transport {
    func perform(_ request: URLRequest) async throws -> Data {
        XCTFail("Unexpected receiver traffic")
        throw URLError(.cancelled)
    }
}


private struct OfflineCaptureTransport: Transport {
    func perform(_ request: URLRequest) async throws -> Data {
        throw URLError(.notConnectedToInternet)
    }
}
