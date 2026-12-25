import AppKit
@_spi(Apps) import UFBUI

extension Composer {
    var takesChanges: Bool { report == nil && !busy }

    func pasteImage(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard !busy, report == nil else { return false }
        do {
            guard let data = board.data(forType: type) else { throw Problem("Could not read the clipboard image.") }
            try draft.addImage(data)
            place(Array(draft.files.suffix(1)))
            status = ""
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }

    /// Paste files or a picture without the text having the keyboard.
    func pasteFiles(from board: NSPasteboard) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let files = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !files.isEmpty { return attach(files) }
        guard let type = board.availableType(from: [.png, .tiff]) else { return false }
        return pasteImage(from: board, type: type)
    }
}
