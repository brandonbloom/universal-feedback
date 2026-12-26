import AppKit
import XCTest
@testable import Feedback
@testable @_spi(Apps) import UFBUI

final class PasteTests: XCTestCase {
    @MainActor
    func testPasteImagesAndText() throws {
        _ = NSApplication.shared
        let model = Composer()
        let scroll = MessageTextView.scrollableTextView()
        let text = try XCTUnwrap(scroll.documentView as? MessageTextView)
        text.isRichText = false
        text.model = model
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("A report", forType: .string)
        XCTAssertTrue(text.readSelection(from: board))
        XCTAssertEqual(model.draft.message, "A report")
        text.selectAll(nil)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let tiff = try XCTUnwrap(bitmap.representation(using: .tiff, properties: [:]))
        board.clearContents()
        board.setData(tiff, forType: .tiff)
        XCTAssertTrue(text.readSelection(from: board))
        board.setData(png, forType: .png)
        XCTAssertTrue(text.readSelection(from: board))
        XCTAssertEqual(model.draft.files.map(\.bytes), [tiff, png])
        XCTAssertEqual(model.draft.files.map(\.info.mediaType), ["image/tiff", "image/png"])
        XCTAssertEqual(MessageDocument.words(model.draft.message), "A report")
        XCTAssertEqual(Set(model.draft.document.blocks.map(\.id)), Set(model.draft.files.map(\.id)))
        XCTAssertEqual(text.string, "A report")
        model.busy = true
        XCTAssertFalse(text.readSelection(from: board))
        model.busy = false
        model.review()
        XCTAssertFalse(text.readSelection(from: board))
        model.edit()
        XCTAssertThrowsError(try model.draft.addImage(Data([1])))
        for _ in 2..<16 { try model.draft.addImage(png) }
        XCTAssertFalse(text.readSelection(from: board))
        XCTAssertEqual(model.draft.files.count, 16)
    }
}
