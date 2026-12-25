import UniformTypeIdentifiers
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

@MainActor final class SharedInboxTests: XCTestCase {
    private var root: URL!
    private var inbox: SharedInbox { SharedInbox(folder: root.appending(path: "Shared")) }

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func share(_ message: String, _ providers: [NSItemProvider] = []) async throws {
        var items = try SharedItems(staging: root.appending(path: UUID().uuidString))
        for provider in providers { try await items.add(provider) }
        try inbox.add(SharedDraft(message: message, files: items.draft.files), staged: items.staging)
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
    }

    func testTargetsUseTheSameGroup() {
        XCTAssertEqual(SharedInbox.group("com.example.app"), "group.com.example.app")
        XCTAssertEqual(SharedInbox.group("com.example.app.share"), "group.com.example.app")
        XCTAssertNotNil(SharedInbox(), "The app is missing its app group entitlement")
    }

    func testScreenshotBecomesAnEditableDraft() async throws {
        let source = root.appending(path: "Screenshot.png")
        let bytes = try XCTUnwrap(image().pngData())
        try bytes.write(to: source)
        let provider = try XCTUnwrap(NSItemProvider(contentsOf: source))
        provider.suggestedName = "Screenshot"
        try await share("The button is missing", [provider])

        let library = Library(folder: root.appending(path: "Library"))
        let presentation = FeedbackPresentation(library: library)
        presentation.receive(inbox, useHousehold: true)
        XCTAssertNil(presentation.error)
        let draft = try XCTUnwrap(presentation.selected)
        XCTAssertEqual(draft.document.opening, "The button is missing")
        XCTAssertEqual(draft.document.blocks.map(\.id), draft.files.map(\.id))
        XCTAssertEqual(draft.destination, Household.origin.absoluteString)
        XCTAssertEqual(draft.files.map(\.bytes), [bytes])
        XCTAssertEqual(draft.files.first?.info.name, "Screenshot.png")
        XCTAssertEqual(draft.files.first?.info.mediaType, "image/png")
        XCTAssertNil(draft.frozen)
        XCTAssertEqual(library.entries.map(\.id), [draft.id])
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testSharingKeepsTheOpenEditorAndImportsOnce() async throws {
        let library = Library(folder: root.appending(path: "Library"))
        let presentation = FeedbackPresentation(library: library)
        let open = Report(message: "Still writing")
        presentation.selected = open
        try await share("First")
        try await share("Second")
        presentation.receive(inbox, useHousehold: false)
        XCTAssertEqual(presentation.selected?.id, open.id)
        XCTAssertEqual(library.entries.map(\.title), ["Second", "First"])
        presentation.receive(inbox, useHousehold: false)
        XCTAssertEqual(library.entries.count, 2)
    }

    func testInterruptedImportKeepsLaterEdits() async throws {
        try await share("Shared")
        let id = try XCTUnwrap(inbox.pending().first)
        let library = Library(folder: root.appending(path: "Library"))
        try library.reload()
        var edited = Report(message: "Edited")
        edited.id = id
        try library.save(edited)
        try library.receive(inbox, useHousehold: false)
        XCTAssertEqual(try library.load(id).message, "Edited")
        XCTAssertTrue(try inbox.pending().isEmpty)
    }

    func testDamagedShareDoesNotBlockOthers() async throws {
        try await share("Good")
        try FileManager.default.createDirectory(at: inbox.folder.appending(path: UUID().uuidString),
                                                withIntermediateDirectories: true)
        let library = Library(folder: root.appending(path: "Library"))
        XCTAssertThrowsError(try library.receive(inbox, useHousehold: false))
        XCTAssertEqual(library.entries.map(\.title), ["Good"])
        XCTAssertEqual(try inbox.pending().count, 1)
    }

    func testInMemoryImagesLinksAndText() async throws {
        var items = try SharedItems(staging: root.appending(path: "items"))
        // Matches the item that the screenshot editor provides.
        try await items.add(NSItemProvider(item: image(), typeIdentifier: UTType.image.identifier))
        try await items.add(NSItemProvider(object: image()))
        try await items.add(NSItemProvider(object: NSURL(string: "https://example.org/page")!))
        try await items.add(NSItemProvider(object: "Selected text" as NSString))
        XCTAssertEqual(items.draft.files.count, 2)
        for file in items.draft.files {
            XCTAssertTrue(file.type.hasPrefix("image/"), "\(file)")
            XCTAssertNotNil(UIImage(contentsOfFile: items.url(file).path), "\(file)")
        }
        XCTAssertEqual(items.draft.message, "https://example.org/page\n\nSelected text")
        items.remove(items.draft.files[0])
        XCTAssertEqual(items.draft.files.count, 1)
    }

    func testLimitsMatchTheComposer() async throws {
        var items = try SharedItems(staging: root.appending(path: "items"))
        let large = root.appending(path: "large.bin")
        try Data(count: (16 << 20) + 1).write(to: large)
        do {
            try await items.add(XCTUnwrap(NSItemProvider(contentsOf: large)))
            XCTFail("Added an oversized file")
        } catch ShareIssue.items {}
        XCTAssertTrue(items.draft.files.isEmpty)
        XCTAssertEqual(SharedItems.filename(String(repeating: "a", count: 200) + ".png", type: .png, number: 2), "Shared file 2.png")
        XCTAssertEqual(SharedItems.filename("Notes.txt", type: .plainText, number: 1), "Notes.txt")
        XCTAssertThrowsError(try inbox.add(SharedDraft(message: String(repeating: "a", count: 16_385)), staged: items.staging))
    }
}
