import SwiftUI
import UIKit
import UFB
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

/// Drives the real text views the way typing, pasting and deleting do.
@MainActor
final class MessageEditorTests: XCTestCase {
    @MainActor
    private final class Model: ObservableObject {
        @Published var report = Report(message: "First. Then.")
        let cursor = MessageCursor()
    }

    private struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            ScrollView {
                MessageBlocks(draft: $model.report, comments: [:], open: { _ in nil }) { after, text in
                    MessageEditor(text: text, draft: $model.report, after: after, cursor: model.cursor, paste: { _ in }) {
                        if let after { model.cursor.focus = model.report.unplace(after) }
                    }
                } actions: { _ in EmptyView() }
            }
        }
    }

    private func show(_ model: Model) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        return window
    }

    private func editors(_ view: UIView) -> [MessageTextView] {
        (view as? MessageTextView).map { [$0] } ?? view.subviews.flatMap { editors($0) }
    }

    // A fresh simulator can take over 30 seconds to load its keyboard.
    private func wait(line: UInt = #line, _ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(90)
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(predicate(), line: line)
    }

    func testRemovingAPasswordAndPuttingItBack() async throws {
        let model = Model()
        model.report.message = "My password: plum-42-sky fails."
        let window = try show(model)
        defer { window.isHidden = true }
        try await wait { editors(window).count == 1 }
        let text = editors(window)[0]
        func names() -> [String] { (text.accessibilityCustomActions ?? []).map(\.name) }
        func choose(_ name: String) throws {
            let action = try XCTUnwrap(text.accessibilityCustomActions?.first { $0.name == name })
            XCTAssertEqual(action.actionHandler?(action), true)
        }
        try await wait { names() == ["Remove “plum-42-sky”", "Keep “plum-42-sky”"] }
        try choose("Remove “plum-42-sky”")
        XCTAssertEqual(model.report.message, "My password: [removed] fails.")
        XCTAssertEqual(names(), ["Put Back"])
        try choose("Put Back")
        XCTAssertEqual(model.report.message, "My password: plum-42-sky fails.")
        try choose("Keep “plum-42-sky”")
        XCTAssertEqual(names(), [])

        // The caret stays out of a bar, and backspace takes all of it.
        model.report.message = "Say [removed]"
        try await wait { text.text == "Say [removed]" }
        XCTAssertTrue(text.becomeFirstResponder())
        text.selectedRange = NSRange(location: 11, length: 0)
        XCTAssertEqual(text.selectedRange.location, 13)
        text.deleteBackward()
        // The system takes the space before it too, as for any deleted word.
        XCTAssertEqual(model.report.message, "Say")
    }

    func testWritingAroundAPicture() async throws {
        let model = Model()
        let window = try show(model)
        defer { window.isHidden = true }
        try await wait { editors(window).count == 1 }
        let opening = editors(window)[0]
        XCTAssertTrue(opening.becomeFirstResponder())
        opening.selectedRange = NSRange(location: 6, length: 0)
        try await wait { model.cursor.position?.offset == 6 }

        try model.report.attach(sampleScreenshot(), name: "Results.png", type: "image/png")
        let picture = model.report.files[0]
        model.cursor.focus = model.report.place(picture, at: model.cursor.position)
        try await wait { editors(window).count == 2 && editors(window)[1].isFirstResponder }
        let next = editors(window)[1]
        next.insertText("Next. ")
        XCTAssertEqual(MessageDocument.words(model.report.message), "First.\n\nNext. Then.")
        XCTAssertGreaterThan(next.frame.width, 200)

        next.selectedRange = NSRange(location: 0, length: 0)
        next.deleteBackward()
        try await wait { editors(window).count == 1 && opening.isFirstResponder }
        XCTAssertEqual(model.report.message, "First.\n\nNext. Then.")
        XCTAssertEqual(model.report.files.map(\.id), [picture.id], "The picture moves to the gallery")
    }

    /// A letter that wraps the line makes the screen update before the view reports the letter.
    func testUpdatesKeepWhatWasJustTyped() async throws {
        let model = Model()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func editor(_ view: UIView) -> MessageTextView? {
            view as? MessageTextView ?? view.subviews.lazy.compactMap { editor($0) }.first
        }
        func wait(line: UInt = #line, _ predicate: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(90)
            while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(predicate(), line: line)
        }
        try await wait { editor(window)?.text == "First. Then." }
        let box = try XCTUnwrap(editor(window))
        box.text = "First. Then. N"
        // The view takes the focus request when it updates.
        model.cursor.focus = MessagePosition()
        model.objectWillChange.send()
        try await wait { model.cursor.focus == nil }
        XCTAssertEqual(box.text, "First. Then. N")

        model.report.message = "Something else."
        try await wait { box.text == "Something else." }
    }

    func testLateUpdatesNeverReplaceTyping() {
        var text = ""
        let editor = MessageEditor(text: Binding { text } set: { text = $0 }, draft: .constant(Report()), after: nil,
                                   cursor: MessageCursor(), paste: { _ in }, deleteAbove: {})
        let coordinator = editor.makeCoordinator(), view = UITextView()
        for typed in ["a", "ab", "a", "ac"] {
            view.text = typed
            coordinator.textViewDidChange(view)
        }
        XCTAssertEqual(text, "ac")
        for late in ["", "a", "a", "ab", "ac", "ac"] { XCTAssertFalse(coordinator.replaces(with: late), late) }
        XCTAssertTrue(coordinator.replaces(with: ""), "Sending a reply empties the box")
        XCTAssertFalse(coordinator.replaces(with: ""))
    }

    /// Letters arrive while the screen grows, saves and draws. None may go missing, in a new draft or in a reply.
    func testTypingKeepsEveryLetter() async throws {
        let text = "The kitchen list. It has 140 items, and the page stops at about 50. I scrolled down twice and waited. Then I closed it."
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        try library.reload()
        var sent = Report(message: "The list stops loading.", destination: "https://example.org")
        sent.frozen = try sent.sentCopy()
        sent.delivered = true
        let tracked = try JSONDecoder().decode(TrackedReport.self, from: Data(
            #"{"report": "https://example.org/1", "received": "2026-12-20T12:00:00Z", "messages": []}"#.utf8))
        let conversation = try Conversation(sent, in: library, tracked: tracked)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (report, open) in [(Report(), nil), (sent, conversation)] {
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: Editor(
                report: report, library: library, session: HouseholdSession(device: nil),
                signIns: SignIns(vault: sampleVault([])), conversation: open))
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            func editor(_ view: UIView) -> MessageTextView? {
                view as? MessageTextView ?? view.subviews.lazy.compactMap { editor($0) }.first
            }
            let deadline = ContinuousClock.now + .seconds(90)
            while editor(window) == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            let box = try XCTUnwrap(editor(window))
            box.becomeFirstResponder()
            for (index, letter) in text.enumerated() {
                box.insertText(String(letter))
                try await Task.sleep(for: .milliseconds(index % 3 * 12))
            }
            XCTAssertEqual(box.text, text)
            if let open { XCTAssertEqual(open.reply.message, text) }
        }
    }
}
