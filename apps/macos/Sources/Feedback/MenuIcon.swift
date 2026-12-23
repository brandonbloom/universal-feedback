import AppKit

/// What the menu bar icon has to say, most urgent first.
enum MenuIcon: Equatable {
    case recording(seconds: Int)
    /// The receiver’s number for the report that was just sent.
    case sent(String?)
    case idle(draft: Bool, waiting: Bool)

    var label: String {
        switch self {
        case .recording(let seconds): return "Universal Feedback, recording, \(seconds) seconds. Click to stop."
        case .sent: return "Universal Feedback, sent"
        case .idle(let draft, let waiting):
            return (["Universal Feedback"] + (waiting ? ["reply waiting"] : []) + (draft ? ["unsent draft"] : []))
                .joined(separator: ", ")
        }
    }

    /// The text beside or instead of the picture.
    var title: String {
        switch self {
        case .recording(let seconds): return String(format: " %d:%02d", seconds / 60, seconds % 60)
        case .sent(let number): return number.map { " " + $0 } ?? ""
        case .idle: return ""
        }
    }

    /// The short number in a receiver’s name for a report, such as #46 in “Corkboard #46”.
    static func number(in reference: String?) -> String? {
        reference?.firstMatch(of: #/#\d{1,7}\b/#).map { String($0.output) }
    }

    @MainActor func apply(to item: NSStatusItem) {
        guard let button = item.button else { return }
        let text = title
        item.length = text.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)]
        switch self {
        case .recording:
            button.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
            attributes[.foregroundColor] = NSColor.systemRed
        case .sent:
            button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        case .idle(let draft, let waiting):
            button.image = .feedbackMark(draft: draft, waiting: waiting)
        }
        button.attributedTitle = NSAttributedString(string: text, attributes: attributes)
        button.setAccessibilityLabel(label)
    }
}

extension NSImage {
    /// The mark with a dot for something to read, or else a pencil for an active draft. Both would crowd it.
    @MainActor static func feedbackMark(draft: Bool, waiting: Bool) -> NSImage {
        let mark = feedbackMark
        guard draft || waiting else { return mark }
        let image = NSImage(size: mark.size, flipped: false) { bounds in
            mark.draw(in: bounds)
            func clear(_ circle: CGRect) {
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: circle).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
            }
            if !waiting, let pencil = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .black)) {
                clear(CGRect(x: bounds.maxX - 11.5, y: -1, width: 12.5, height: 12.5))
                pencil.draw(in: CGRect(x: bounds.maxX - 9.5, y: 0, width: 10, height: 10))
            }
            if waiting {
                clear(CGRect(x: bounds.maxX - 8.5, y: bounds.maxY - 8.5, width: 9.5, height: 9.5))
                NSColor.black.setFill()
                NSBezierPath(ovalIn: CGRect(x: bounds.maxX - 6.5, y: bounds.maxY - 6.5, width: 6, height: 6)).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
