import SwiftUI

extension ColorScheme {
    private static let ink = Color(red: 22 / 255, green: 35 / 255, blue: 53 / 255)
    private static let paper = Color(red: 243 / 255, green: 241 / 255, blue: 235 / 255)

    var feedbackForeground: Color { self == .dark ? Self.paper : Self.ink }
    var feedbackBackground: Color { self == .dark ? Self.ink : Self.paper }
}

#if os(iOS)
/// The one button that finishes what the screen is for.
private struct MainButton: ViewModifier {
    @Environment(\.colorScheme) private var colors
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(enabled ? AnyShapeStyle(colors.feedbackBackground) : AnyShapeStyle(.secondary))
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .tint(colors.feedbackForeground)
    }
}

extension View {
    /// Put `disabled` after this, so the button can look disabled.
    func mainButton() -> some View { modifier(MainButton()) }
}
#endif

#if os(macOS)
extension NSImage {
    @MainActor static let feedbackMark: NSImage = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        let image = bundle.url(forResource: "FeedbackMark", withExtension: "pdf")
            .flatMap { NSImage(contentsOf: $0) } ?? NSImage(systemSymbolName: "text.bubble", accessibilityDescription: nil)!
        image.size = NSSize(width: 20, height: 20)
        image.isTemplate = true
        image.accessibilityDescription = "Universal Feedback Bus"
        return image
    }()
}
#endif
