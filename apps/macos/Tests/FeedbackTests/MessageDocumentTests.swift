import AppKit
import SwiftUI
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class MessageDocumentTests: XCTestCase {
    private let first = UUID(uuidString: "ad5c44ec-39ed-422d-811d-cdd884676870")!
    private let second = UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!
    private func reference(_ id: UUID, _ label: String = "a.png") -> String {
        "![\(label)](artifacts/\(id.uuidString.lowercased()))"
    }

    func testTypedTextSurvivesExactly() {
        let texts = ["", "One.", "\n", "One.\n", "\nOne.", "One.\n\nTwo.\n\n", "  spaced  ", "e\u{301} 🧪", "One.\r\nTwo.\r"]
        for opening in texts {
            for middle in texts {
                for end in texts {
                    var document = MessageDocument(reference(first) + "\n\n" + reference(second))
                    document.opening = opening
                    document.setText(middle, after: first)
                    document.setText(end, after: second)
                    let copy = MessageDocument(document.message)
                    XCTAssertEqual(copy, document)
                    XCTAssertEqual(Array(copy.opening.utf16), Array(opening.utf16))
                    XCTAssertEqual(Array(copy.text(after: first).utf16), Array(middle.utf16))
                    XCTAssertEqual(Array(copy.text(after: second).utf16), Array(end.utf16))
                }
            }
        }
    }

    func testOnlyAReferenceInItsOwnParagraphIsPlaced() {
        let line = reference(first)
        for message in ["See \(line) here.", "See:\n\(line)", "\(line)\nmore", "```\n\n\(line)\n\n```", "    text",
                        "~~~~\n\n~~~\n\n\(line)", "![a](https://example.org/a.png)"] {
            let document = MessageDocument(message)
            XCTAssertTrue(document.blocks.isEmpty, message)
            XCTAssertEqual(document.message, message)
        }
        XCTAssertEqual(MessageDocument("```\ncode\n```\n\n\(line)").blocks.map(\.id), [first])
        XCTAssertTrue(MessageDocument(line, knows: { _ in false }).blocks.isEmpty)
        let repeated = "\(line)\n\nAgain:\n\n\(line)"
        XCTAssertEqual(MessageDocument(repeated).blocks.count, 1)
        XCTAssertEqual(MessageDocument(repeated).message, repeated)
        let link = "[clip.mov](<artifacts/\(first.uuidString.lowercased())>)"
        XCTAssertEqual(MessageDocument(link).blocks.first?.picture, false)
        XCTAssertEqual(MessageDocument(link).blocks.first?.label, "clip.mov")
    }

    func testPlaceSplitsAtTheCaretAndRemoveJoins() {
        var document = MessageDocument("Before. After.")
        XCTAssertTrue(document.place(first, label: #"a [1]\b.png"#, at: MessagePosition(offset: 7)))
        XCTAssertEqual(document.message, "Before.\n\n" + reference(first, #"a \[1\]\\b.png"#) + "\n\nAfter.")
        XCTAssertEqual(MessageDocument(document.message).blocks.first?.label, #"a [1]\b.png"#)
        XCTAssertFalse(document.place(first, label: "again", at: nil))
        XCTAssertTrue(document.place(second, label: "end.mov", picture: false, at: nil))
        XCTAssertEqual(document.blocks.map(\.id), [first, second])
        XCTAssertTrue(document.message.hasSuffix("\n\n[end.mov](artifacts/\(second.uuidString.lowercased()))"))
        document.remove(first)
        XCTAssertEqual(document.opening, "Before.\n\nAfter.")
        var emoji = MessageDocument("👩‍👩‍👧")
        XCTAssertTrue(emoji.place(first, label: "a", at: MessagePosition(offset: 3)))
        XCTAssertEqual(MessageDocument.words(emoji.message), "👩‍👩‍👧")
        var code = MessageDocument("```\none\n\ntwo\n```")
        XCTAssertFalse(code.place(first, label: "a", at: MessagePosition(offset: 7)))
        XCTAssertEqual(code.message, "```\none\n\ntwo\n```")
    }

    func testMovePassesOneParagraphOrFileAtATime() throws {
        let start = MessageDocument(["One.", "Two.", reference(first), reference(second), "Three."].joined(separator: "\n\n"))
        XCTAssertNil(start.moving(UUID(), up: true))
        let up = try XCTUnwrap(start.moving(first, up: true))
        XCTAssertEqual(up.message, ["One.", reference(first), "Two.", reference(second), "Three."].joined(separator: "\n\n"))
        XCTAssertEqual(up.moving(first, up: false), start)
        XCTAssertNil(up.moving(first, up: true)?.moving(first, up: true))
        XCTAssertEqual(start.moving(first, up: false)?.blocks.map(\.id), [second, first])
        XCTAssertNil(start.moving(second, up: false)?.moving(second, up: false))
        let code = MessageDocument("```\na\n\nb\n```\n\n" + reference(first))
        XCTAssertEqual(code.moving(first, up: true)?.message, reference(first) + "\n\n```\na\n\nb\n```")
    }

    func testFilenamesAreNotTheReportersWords() throws {
        var draft = Draft()
        draft.message = "Look here."
        draft.title = FeedbackTitle(text: "Look", generated: true)
        try draft.addImage(sampleScreenshot())
        XCTAssertNotNil(draft.place(draft.files[0], at: nil))
        XCTAssertNotNil(draft.title, "Placing a picture keeps the suggested subject")
        XCTAssertNil(MissingAttachment.check(message: draft.message, mediaTypes: []))
        XCTAssertTrue(MessageDocument.summary(draft.message).contains("[Screenshot-"))
        let name = draft.files[0].info.name
        XCTAssertEqual(try draft.review().report.message, "Look here.\n\n![\(name)](<attachments/\(name)>)")
        draft.remove(draft.files[0].id)
        XCTAssertEqual(draft.message, "Look here.")
        XCTAssertTrue(draft.files.isEmpty)
    }

    @MainActor
    func testOnePictureGoesToTheCaretAndSeveralGoToTheGallery() throws {
        let model = Composer()
        model.draft.message = "Before. After."
        model.cursor.position = MessagePosition(offset: 7)
        let files = try (1...3).map { try Evidence(image: sampleScreenshot(rows: $0), name: "Step \($0)") }
        model.draft.append([files[0]])
        model.place([files[0]])
        XCTAssertEqual(model.draft.document.opening, "Before.")
        XCTAssertEqual(model.draft.document.text(after: files[0].id), "After.")
        XCTAssertEqual(model.cursor.focus, MessagePosition(after: files[0].id))
        model.draft.append(Array(files[1...]))
        model.place(Array(files[1...]))
        XCTAssertEqual(model.draft.document.blocks.map(\.id), [files[0].id])
    }

    // Drive the real window: type, paste, keep typing and delete back into the text.
    @MainActor
    func testEditingAroundAPictureInTheComposer() async throws {
        _ = NSApplication.shared
        let model = Composer()
        let window = NSWindow(contentViewController: NSHostingController(rootView: Editor(model: model) {}))
        window.setContentSize(NSSize(width: 560, height: 640))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func editors(_ view: NSView?) -> [MessageTextView] {
            guard let view else { return [] }
            return (view as? MessageTextView).map { [$0] } ?? view.subviews.flatMap { editors($0) }
        }
        try await wait { window.firstResponder is MessageTextView }
        let opening = try XCTUnwrap(window.firstResponder as? MessageTextView)
        opening.insertText("First. Then.", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(model.draft.message, "First. Then.")
        opening.setSelectedRange(NSRange(location: 6, length: 0))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setData(sampleScreenshot(), forType: .png)
        XCTAssertTrue(opening.readSelection(from: board))
        let id = try XCTUnwrap(model.draft.files.first?.id)
        try await wait { (window.firstResponder as? MessageTextView)?.after == id }
        let next = try XCTUnwrap(window.firstResponder as? MessageTextView)
        next.insertText("Next. ", replacementRange: next.selectedRange())
        XCTAssertEqual(MessageDocument.words(model.draft.message), "First.\n\nNext. Then.")
        XCTAssertEqual(editors(window.contentView).count, 2)
        try await wait { next.frame.height > 10 && next.frame.width > 300 }
        next.setSelectedRange(NSRange(location: 0, length: 0))
        next.deleteBackward(nil)
        XCTAssertEqual(model.draft.message, "First.\n\nNext. Then.")
        XCTAssertEqual(model.draft.files.map(\.id), [id])
        try await wait { window.firstResponder === opening }
        XCTAssertEqual(opening.selectedRange().location, 6)
    }

    // The empty space below the message belongs to it.
    @MainActor
    func testClickingBelowTheMessageContinuesIt() async throws {
        _ = NSApplication.shared
        let model = Composer()
        model.draft.message = "Short."
        let window = NSWindow(contentViewController: NSHostingController(rootView: Editor(model: model) {}))
        window.setContentSize(NSSize(width: 560, height: 640))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await wait { (window.firstResponder as? MessageTextView).map { $0.frame.height > 300 } == true }
        let text = try XCTUnwrap(window.firstResponder as? MessageTextView)
        XCTAssertEqual(text.selectedRange().location, 0)
        let low = text.convert(NSPoint(x: 20, y: text.bounds.height - 10), to: nil)
        text.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: low, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        XCTAssertEqual(text.selectedRange(), NSRange(location: 6, length: 0))
    }

    @MainActor
    func testAFreshDraftStartsInTheMessage() async throws {
        _ = NSApplication.shared
        let model = Composer()
        // Keyboard Navigation decides where AppKit starts, so the composer has to ask.
        XCTAssertEqual(model.cursor.focus, MessagePosition())
        let window = NSWindow(contentViewController: NSHostingController(rootView: Editor(model: model) {}))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await wait { window.firstResponder is MessageTextView && model.cursor.focus == nil }
        let first = window.firstResponder

        // A new draft replaces the text view that first sees the request.
        let started = await model.newDraft()
        XCTAssertTrue(started)
        try await wait {
            window.firstResponder is MessageTextView && window.firstResponder !== first && model.cursor.focus == nil
        }

        // Once the person moves on, later updates leave them there.
        XCTAssertTrue(window.makeFirstResponder(nil))
        model.draft.message = "Edited"
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(window.firstResponder is MessageTextView)
    }

    // Type after “To” in the real window, then pick a suggestion with the keyboard.
    @MainActor
    func testTypingAndPickingADestination() async throws {
        _ = NSApplication.shared
        let model = Composer()
        model.configureReceiver(port: "50123", approval: nil)
        model.choices = .remembering(["sam@example.org", "alex@example.org"])
        let window = NSWindow(contentViewController: NSHostingController(rootView: Editor(model: model) {}))
        window.setContentSize(NSSize(width: 560, height: 640))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await wait { window.firstResponder is MessageTextView && model.cursor.focus == nil }
        func find(_ view: NSView?) -> NSTextField? {
            guard let view else { return nil }
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        func press(_ key: String, _ code: UInt16) throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)))
            }
        }
        let to = try XCTUnwrap(find(window.contentView))
        XCTAssertEqual(to.stringValue, "Local feedback")
        XCTAssertTrue(window.makeFirstResponder(to))
        try await wait { (to.currentEditor()?.selectedRange.length ?? 0) == "Local feedback".count }
        let editor = try XCTUnwrap(to.currentEditor() as? NSTextView)
        editor.insertText("kim@example.or", replacementRange: editor.selectedRange())
        try await wait { model.email == "kim@example.or" }
        editor.insertText("g", replacementRange: editor.selectedRange())
        try await wait { model.email == "kim@example.org" }
        try press("\r", 36)
        try await wait { window.firstResponder is MessageTextView }

        XCTAssertTrue(window.makeFirstResponder(to))
        try await wait { (to.currentEditor()?.selectedRange.length ?? 0) == "kim@example.org".count }
        let again = try XCTUnwrap(to.currentEditor() as? NSTextView)
        again.insertText("example", replacementRange: again.selectedRange())
        try await wait { model.unfinished == "example" }
        XCTAssertNil(model.email)
        XCTAssertNil(model.receiver)
        // The model changes at once. Let the field update too, as it does between real keystrokes.
        try await Task.sleep(for: .milliseconds(100))
        try press(String(UnicodeScalar(NSDownArrowFunctionKey)!), 125)
        try await Task.sleep(for: .milliseconds(100))
        try press("\r", 36)
        try await wait { model.email == "alex@example.org" && window.firstResponder is MessageTextView }
        XCTAssertEqual(model.draft.message, "")

        // Tab takes the highlighted suggestion. Return keeps a finished address.
        func type(_ text: String) async throws {
            XCTAssertTrue(window.makeFirstResponder(to))
            try await wait { (to.currentEditor()?.selectedRange.length ?? 0) == to.stringValue.count }
            let field = try XCTUnwrap(to.currentEditor() as? NSTextView)
            field.insertText(text, replacementRange: field.selectedRange())
            try await wait { model.destinationText == text }
            try await Task.sleep(for: .milliseconds(100))
        }
        try await type("sa")
        try press("\t", 48)
        try await wait { model.email == "sam@example.org" && window.firstResponder is MessageTextView }
        try await type("sam@example.or")
        try press("\r", 36)
        try await wait { model.email == "sam@example.or" && window.firstResponder is MessageTextView }

        // Escape puts the last destination back.
        try await type("ale")
        try press("\u{1b}", 53)
        try await wait { model.email == "sam@example.or" && window.firstResponder is MessageTextView }

        try await type("https://github.com/Owner/Repo/issues/123")
        XCTAssertNil(model.email)
        XCTAssertNil(model.receiver)
        try press("\r", 36)
        try await wait { model.destinationText == "owner/repo" && window.firstResponder is MessageTextView }
        XCTAssertEqual(model.external?.url.absoluteString, "ufb+github://github.com/owner/repo")
    }

    @MainActor
    private func wait(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(predicate())
    }
}
