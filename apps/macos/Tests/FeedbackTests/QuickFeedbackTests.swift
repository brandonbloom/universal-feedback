import AppKit
import SwiftUI
import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class QuickFeedbackTests: XCTestCase {
    private func directory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    /// A 200 × 100 point display at twice the resolution. The left half is red and the right half is blue.
    private func screen(_ windows: [ScreenWindow] = []) throws -> FrozenScreen {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        return FrozenScreen(display: 7, size: CGSize(width: 200, height: 100),
                            image: try XCTUnwrap(context.makeImage()), windows: windows)
    }

    private let front = ScreenWindow(id: 1, app: "Front", pid: 1, frame: CGRect(x: 10, y: 10, width: 50, height: 50))
    private let back = ScreenWindow(id: 2, app: "Back", pid: 2, frame: CGRect(x: 40, y: 40, width: 200, height: 90))

    func testClickPicksTheTopWindowAndDragPicksAnArea() throws {
        let screen = try screen([front, back])
        XCTAssertEqual(screen.target(at: CGPoint(x: 45, y: 45)).window, 1)
        let behind = screen.target(at: CGPoint(x: 100, y: 80))
        XCTAssertEqual(behind.window, 2)
        XCTAssertEqual(behind.frame, CGRect(x: 40, y: 40, width: 160, height: 60))
        XCTAssertEqual(screen.target(at: CGPoint(x: 5, y: 95)), screen.whole)
        XCTAssertNil(screen.target(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 9, y: 40)))
        let area = try XCTUnwrap(screen.target(from: CGPoint(x: 150, y: 90), to: CGPoint(x: 250, y: 20)))
        XCTAssertEqual(area.frame, CGRect(x: 150, y: 20, width: 50, height: 70))
        XCTAssertNil(area.window)
        XCTAssertEqual(area.live.area, area.frame)
    }

    func testPicturesKeepTheScreensResolution() throws {
        let screen = try screen()
        let area = try XCTUnwrap(screen.target(from: CGPoint(x: 120, y: 10), to: CGPoint(x: 160, y: 40)))
        let picture = try screen.picture(of: area)
        let image = try XCTUnwrap(NSBitmapImageRep(data: picture.bytes))
        XCTAssertEqual([image.pixelsWide, image.pixelsHigh], [80, 60])
        let color = try XCTUnwrap(image.colorAt(x: 40, y: 30)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.blueComponent, 0.9)
        XCTAssertLessThan(color.redComponent, 0.1)
        XCTAssertFalse(picture.info.name.contains("Front"))
    }

    func testWindowListLeavesOutOursAndMenus() {
        func window(_ id: Int, pid: Int, layer: Int = 0, x: Double, size: Double = 300) -> [String: Any] {
            // The window server reports bridged numbers.
            [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: pid),
             kCGWindowLayer as String: NSNumber(value: layer),
             kCGWindowOwnerName as String: "App \(id)", kCGWindowAlpha as String: 1.0,
             kCGWindowBounds as String: ["X": x, "Y": 50.0, "Width": size, "Height": size]]
        }
        let list = [window(1, pid: 9, x: 1100), window(2, pid: 5, layer: 25, x: 1100), window(3, pid: 5, x: 1100),
                    window(4, pid: 5, x: 1100, size: 10), window(5, pid: 5, x: 0), window(6, pid: 6, x: 1200)]
        let display = CGRect(x: 1000, y: 0, width: 1000, height: 800)
        let windows = FrozenScreen.windows(on: display, in: list, pid: 9)
        XCTAssertEqual(windows.map(\.id), [3, 6])
        XCTAssertEqual(windows.first?.frame, CGRect(x: 100, y: 50, width: 300, height: 300))
    }

    @MainActor
    func testPicturesStayBesideTheMessage() async throws {
        let model = Composer()
        model.draft.message = "Two things"
        let picture = Evidence(name: "a.png", mediaType: "image/png")
        await withCheckedContinuation { done in
            model.capture.perform(model: model, inline: false, finished: { done.resume() }) { [picture] }
        }
        XCTAssertFalse(model.capture.active)
        XCTAssertEqual(model.draft.files.map(\.id), [picture.id])
        XCTAssertEqual(model.draft.message, "Two things")
    }

    @MainActor
    func testClosedWindowDoesNotTakeTheCaret() async throws {
        let model = Composer()
        func window() -> NSWindow {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: MessageEditor(model: model, minimumHeight: 80))
            return window
        }
        func wait(_ done: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !done(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(done())
        }
        let full = window()
        full.makeKeyAndOrderFront(nil)
        try await wait { model.cursor.focus == nil && full.firstResponder is MessageTextView }
        full.orderOut(nil)
        model.cursor.focus = MessagePosition()
        model.draft.message = "Update the closed window"
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotNil(model.cursor.focus)
        let form = window()
        form.makeKeyAndOrderFront(nil)
        defer { form.close() }
        try await wait { model.cursor.focus == nil && form.firstResponder is MessageTextView }
    }

    @MainActor
    func testEmptyFormLeavesTheActiveDraft() async throws {
        let store = DraftStore(directory: directory())
        let model = Composer()
        await model.restoreDrafts(from: store)
        model.draft.message = "Active"
        let id = model.localID
        let started = await model.newDraft(suggestCapture: false, keepingActive: true)
        XCTAssertTrue(started)
        XCTAssertFalse(model.hasDraft)
        XCTAssertEqual(try store.selected(), id)
        await model.returnToActiveDraft()
        XCTAssertEqual(model.localID, id)
        XCTAssertEqual(model.draft.message, "Active")

        await model.newDraft(suggestCapture: false, keepingActive: true)
        model.draft.message = "Replacement"
        await model.flushDraft()
        await model.returnToActiveDraft()
        XCTAssertEqual(model.draft.message, "Replacement")
        XCTAssertEqual(try store.selected(), model.localID)
        XCTAssertEqual(try store.entries().count, 2)
    }

    @MainActor
    func testDraftStopsBeingActiveAfterADay() async throws {
        let folder = directory()
        let store = DraftStore(directory: folder)
        let model = Composer()
        await model.restoreDrafts(from: store)
        model.draft.message = "Yesterday"
        await model.flushDraft()
        let id = model.localID
        await model.retireDraft(now: Date().addingTimeInterval(23 * 3600))
        XCTAssertEqual(model.localID, id)
        await model.retireDraft(now: Date().addingTimeInterval(25 * 3600))
        XCTAssertFalse(model.hasDraft)
        XCTAssertNil(try store.selected())
        XCTAssertEqual(try store.entries().map(\.id), [id])

        // The same rule applies when the app starts again. Restarting is not a change.
        let marker = folder.appendingPathComponent("selected").path
        for (hours, active) in [(23.0, true), (25.0, false)] {
            try store.select(id)
            let date = Date().addingTimeInterval(-hours * 3600)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: marker)
            let restarted = Composer()
            await restarted.restoreDrafts(from: store)
            XCTAssertEqual(restarted.hasDraft, active)
            XCTAssertEqual(try store.selected(), active ? id : nil)
            if active { XCTAssertEqual(restarted.activity.timeIntervalSince(date), 0, accuracy: 1) }
        }
    }

    @MainActor
    func testUnconfirmedDeliveryStaysActive() async throws {
        let folder = directory()
        let store = DraftStore(directory: folder)
        let draft = Draft(message: "Sent, maybe")
        let id = UUID()
        try store.save(draft, id: id, port: "57704", retry: true)
        try store.select(id)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90 * 3600)],
                                              ofItemAtPath: folder.appendingPathComponent("selected").path)
        let model = Composer()
        await model.restoreDrafts(from: store)
        XCTAssertEqual(model.localID, id)
        await model.retireDraft()
        XCTAssertNotNil(model.report)
    }

    private func tracked(_ json: String) throws -> TrackedReport {
        try JSONDecoder().decode(TrackedReport.self, from: Data(json.utf8))
    }

    @MainActor
    func testRepliesAndQuestionsWait() async throws {
        let recent = RecentFeedback(directory: directory())
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1:57704/reports/1"))
        let json = { (id: UUID) in
            #"{"id":"\#(id)","message":"Search","date":1,"files":[],"report":"\#(address)","repliesRead":0}"#
        }
        let entry = try JSONDecoder().decode(SentFeedback.self, from: Data(json(UUID()).utf8))
        recent.record(entry)
        let start = #"{"report":"x","received":"2026-12-20T00:00:00Z","#
        let reply = try tracked(start + #""messages":[{"from":"team","text":"Thanks"}]}"#)
        recent.noteReplies(reply, to: entry.id)
        XCTAssertEqual(recent.waiting.map(\.text), ["Thanks"])
        XCTAssertNil(recent.waiting.first?.question)
        recent.noteReplies(reply, to: entry.id, read: true)
        XCTAssertTrue(recent.waiting.isEmpty)

        let asked = #""needsReply":true,"messages":[{"from":"team","text":"Thanks"},{"from":"team","text":"Which one?"}"#
        recent.noteReplies(try tracked(start + asked + "]}"), to: entry.id, read: true)
        XCTAssertEqual(recent.waiting.first?.question?.text, "Which one?")
        XCTAssertEqual(recent.waiting.first?.question?.address, address)
        recent.noteReplies(try tracked(start + asked + #",{"from":"reporter","text":"Both"}]}"#), to: entry.id)
        XCTAssertTrue(recent.waiting.isEmpty)
    }

    @MainActor
    func testAnswerGoesToItsReportAndNeverBecomesTheActiveDraft() async throws {
        let store = DraftStore(directory: directory())
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1:57704/reports/1"))
        let question = Question(report: UUID(), address: address, title: "Search", text: "Which one?")
        let answers = Composer()
        let opened = await answers.openAnswer(to: question, in: store)
        XCTAssertTrue(opened)
        answers.draft.message = "Both"
        await answers.flushDraft()

        let later = Composer()
        let reopened = await later.openAnswer(to: question, in: store)
        XCTAssertTrue(reopened)
        XCTAssertEqual(later.draft.message, "Both")
        XCTAssertTrue(later.canSend)
        var sent: UUID?
        later.didSend = { _, _ in sent = later.question?.report }
        let connection = Connection { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url, address)
            return try answer(request, ["ref": "Sample #46"], status: 201)
        }
        var dismissed = false
        await later.sendDraft(connection: connection) { dismissed = true }
        XCTAssertTrue(dismissed, later.status)
        XCTAssertEqual(sent, question.report)
        XCTAssertNil(later.question)
        XCTAssertTrue(try store.entries().isEmpty)
    }

    @MainActor
    func testIconSaysWhatIsGoingOn() {
        XCTAssertEqual(MenuIcon.recording(seconds: 7).title, " 0:07")
        XCTAssertEqual(MenuIcon.number(in: "Corkboard #46"), "#46")
        XCTAssertNil(MenuIcon.number(in: "Local"))
        XCTAssertEqual(MenuIcon.idle(draft: true, waiting: true).label, "Universal Feedback, reply waiting, unsent draft")
        XCTAssertTrue(NSImage.feedbackMark(draft: true, waiting: false).isTemplate)
    }

    @MainActor
    func testPanelsTakeKeysOnlyForTheForm() {
        let frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertFalse(QuickPanel(frame: frame, takesKeys: false).canBecomeKey)
        let form = QuickPanel(frame: frame, takesKeys: true)
        XCTAssertTrue(form.canBecomeKey)
        XCTAssertTrue(form.styleMask.contains(.nonactivatingPanel))
    }

    @MainActor
    func testClickingAndDraggingThePicture() throws {
        let view = FrozenScreenView(screen: try screen([front]))
        let window = QuickPanel(frame: view.frame, takesKeys: false)
        window.contentView = view
        var picked: [ScreenTarget] = [], drags: [Bool] = []
        view.pick = { picked.append($0) }
        view.dragging = { drags.append($0) }
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws {
            // Events measure from the bottom left.
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 100 - y), modifierFlags: [],
                                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                         eventNumber: 0, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        try send(.leftMouseDown, 20, 20)
        try send(.leftMouseUp, 21, 20)
        try send(.leftMouseDown, 100, 20)
        try send(.leftMouseDragged, 150, 60)
        try send(.leftMouseUp, 150, 60)
        XCTAssertEqual(picked.map(\.window), [1, nil])
        XCTAssertEqual(picked.last?.frame, CGRect(x: 100, y: 20, width: 50, height: 40))
        XCTAssertEqual(drags, [false, true, false])
    }
}
