import AppKit
import SwiftUI
import XCTest
@testable import Feedback

final class TmpShots: XCTestCase {
    @MainActor func testShots() async throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(atPath: "/tmp/shots", withIntermediateDirectories: true)
        for dark in [false, true] {
            let model = Composer()
            model.configureReceiver(port: "50123", approval: nil)
            model.draft.message = "I filtered the list and opened a result."
            model.recentAddresses = { ["sam@example.org", "alexandra.jones@example.org", "alex@example.org", "pat@salsa.example"] }
            let window = NSWindow(contentViewController: NSHostingController(rootView: Editor(model: model) {}))
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.setContentSize(NSSize(width: 560, height: 400))
            window.makeKeyAndOrderFront(nil)
            defer { window.close() }
            func find(_ view: NSView?) -> NSTextField? {
                guard let view else { return nil }
                if let field = view as? NSTextField, field.isEditable { return field }
                return view.subviews.lazy.compactMap { find($0) }.first
            }
            try await Task.sleep(for: .milliseconds(600))
            let to = try XCTUnwrap(find(window.contentView))
            window.makeFirstResponder(to)
            for text in ["", "sa", "alex", "alex@example.or", "alex@example.org", "zed"] {
                try await Task.sleep(for: .milliseconds(300))
                if !text.isEmpty {
                    let editor = try XCTUnwrap(to.currentEditor() as? NSTextView)
                    editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
                }
                try await Task.sleep(for: .milliseconds(400))
                let view = window.contentView!
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1120, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = view.bounds.size
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/shots/\(dark ? "dark" : "light")-\(text.isEmpty ? "focus" : text).png"))
            }
        }
    }
}
