import XCTest
@testable import Feedback

final class TitleTests: XCTestCase {
    func testBundleFilename() {
        let id = UUID()
        for title: String? in [nil, "", "   ", "📷", "NUL", "com1", "LPT9"] {
            XCTAssertEqual(FeedbackTitle.bundleFilename(title, id: id), "Feedback-\(id).ufb")
        }
        XCTAssertEqual(FeedbackTitle.bundleFilename("../../Sort / Reset: 42!"), "sort-reset-42.ufb")
        let prefix = String(repeating: "x", count: 47)
        XCTAssertEqual(FeedbackTitle.bundleFilename(prefix + " remaining"), prefix + ".ufb")
    }

    @MainActor
    func testSuggestionAndEdits() async throws {
        let model = Composer()
        model.titles = TitleSuggestions { input in
            XCTAssertEqual(input, "Loses filters")
            return "Filters reset"
        }
        model.draft.message = " Loses filters "
        await model.suggestTitle()
        let first = try model.draft.review().manifest
        XCTAssertEqual(first.subjectSource, "generated")
        XCTAssertEqual(SentFeedback(first).title, "Filters reset")
        model.draft.message = "Edited"
        XCTAssertNil(model.draft.title)
        model.draft.title = FeedbackTitle(text: "Search")
        model.draft.message = "Edited again"
        await model.suggestTitle()
        let second = try model.draft.review().manifest
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(second.subject, "Search")
        XCTAssertNil(second.subjectSource)
        model.draft.title = FeedbackTitle(text: "")
        await model.suggestTitle()
        XCTAssertNil(try model.draft.review().manifest.subject)
    }

    @MainActor
    func testInvalidAndMissingSuggestions() async {
        for result: String? in [nil, " ", "Two\nlines", String(repeating: "🎁", count: 121)] {
            let suggestions = TitleSuggestions { _ in result }
            let title = await suggestions.suggestion(for: "Message")
            XCTAssertNil(title)
        }
        XCTAssertTrue(FeedbackTitle(text: String(repeating: "🎁", count: 120)).valid)
    }
}
