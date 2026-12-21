import XCTest
import UIKit
import UniformTypeIdentifiers
@testable import Feedback

final class AttachmentPreviewTests: XCTestCase {
    func testBundleExportName() {
        XCTAssertEqual(ExportDocument(bundle: Data(), title: nil).filename, "Feedback.ufb")
        XCTAssertEqual(ExportDocument(bundle: Data(), title: "PRN").filename, "Feedback.ufb")
        XCTAssertEqual(ExportDocument(bundle: Data(), title: "Sort / Reset!").filename, "sort-reset.ufb")
    }

    @MainActor
    func testSentImageSurvivesLocalReloadAndIndividualExport() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = Library(folder: folder)
        try library.reload()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 16)).pngData { _ in }
        var report = Report()
        try report.attach(image, name: "sample.png", type: "image/png")
        report.frozen = try report.declaration()
        report.delivered = true
        try library.save(report)
        let saved = try library.load(report.id)
        let file = try XCTUnwrap(saved.files.first)
        let preview = try XCTUnwrap(file.previewImage)
        XCTAssertEqual(preview.size.width / preview.size.height, 10.0 / 16.0)
        let export = ExportDocument(file: file)
        XCTAssertEqual(export.filename, "sample.png")
        XCTAssertEqual(export.data, image)
        XCTAssertEqual(export.type, .png)
        XCTAssertEqual(saved.frozen?.id, report.frozen?.id)
    }

    func testBinaryExportUsesSafeNameAndOriginalBytes() throws {
        let bytes = Data([0, 255, 0, 1])
        for name in ["../outside", "foo:bar", "folder\\file", ".hidden", "bad\nname"] {
            var report = Report()
            try report.attach(bytes, name: name, type: "application/octet-stream")
            let file = try XCTUnwrap(report.files.first)
            XCTAssertNil(file.previewImage)
            let export = ExportDocument(file: file)
            XCTAssertTrue(export.filename.hasPrefix("Attachment-\(file.id.uuidString)."))
            XCTAssertEqual(export.data, bytes)
        }
    }
}
