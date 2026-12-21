import XCTest
@testable import Feedback

final class TitleTests: XCTestCase {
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
        XCTAssertEqual(first.titleSource, "generated")
        XCTAssertEqual(SentFeedback(first).title, "Filters reset")
        model.draft.message = "Edited"
        XCTAssertNil(model.draft.title)
        model.draft.title = FeedbackTitle(text: "Search")
        model.draft.message = "Edited again"
        await model.suggestTitle()
        let second = try model.draft.review().manifest
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(second.title, "Search")
        XCTAssertNil(second.titleSource)
        model.draft.title = FeedbackTitle(text: "")
        await model.suggestTitle()
        XCTAssertNil(try model.draft.review().manifest.title)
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
