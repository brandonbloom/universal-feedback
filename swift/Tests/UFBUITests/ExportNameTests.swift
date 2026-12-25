import XCTest
@testable @_spi(Apps) import UFBUI

final class ExportNameTests: XCTestCase {
    func testAFileNameNeverLeavesItsFolder() {
        for name in ["../outside", "foo:bar", "folder\\file", ".hidden", "bad\nname"] {
            let file = Attachment(info: FileInfo(name: name, mediaType: "text/plain", data: Data([1])), bytes: Data([1]))
            XCTAssertEqual(file.exportName, "Attachment-\(file.id.uuidString).txt")
        }
        XCTAssertEqual(Attachment(info: FileInfo(name: "a.txt", mediaType: "text/plain", data: Data()), bytes: Data()).exportName, "a.txt")
    }
}
