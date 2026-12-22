import SwiftUI
import UIKit
import XCTest
@testable import Feedback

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
                    MessageEditor(text: text, after: after, cursor: model.cursor, paste: { _ in }) {
                        if let after { model.cursor.focus = model.report.unplace(after) }
                    }
                } actions: { _ in EmptyView() }
            }
        }
    }

    func testWritingAroundAPicture() async throws {
        let model = Model()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func editors(_ view: UIView) -> [MessageTextView] {
            (view as? MessageTextView).map { [$0] } ?? view.subviews.flatMap { editors($0) }
        }
        // A fresh simulator can take over 30 seconds to load its keyboard.
        func wait(line: UInt = #line, _ predicate: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(90)
            while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(predicate(), line: line)
        }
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
}
