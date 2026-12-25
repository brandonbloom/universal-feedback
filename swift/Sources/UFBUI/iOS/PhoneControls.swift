#if os(iOS)
import SwiftUI

/// The space around and inside a draft.
@_spi(Apps) public enum DraftSpace {
    public static let margin = 18.0
    public static let row = 48.0
}

/// A labeled line above the message, such as To. What it says follows the label, as in Mail.
@_spi(Apps) public struct FieldRow<Content: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(label: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    public var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(label).foregroundStyle(.secondary).lineLimit(1).fixedSize().accessibilityHidden(true)
            HStack(spacing: 8) { content }.frame(maxWidth: .infinity, minHeight: DraftSpace.row, alignment: .leading)
        }
    }
}

/// Something that went wrong, beside the button that fixes it.
struct ProblemLabel: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
        }
        .font(.callout)
    }
}

/// The bar of buttons below a draft. It floats where the system’s own bars do.
struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.padding(.horizontal, 6).glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.padding(.horizontal, 6).background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08)) }
        }
    }
}

/// A spinner and what it is waiting for, on one line.
struct TightProgress: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            configuration.label.font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Knows whether the clipboard has a picture. Looking doesn’t read it.
struct ClipboardWatch: ViewModifier {
    @Binding var hasImages: Bool
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onAppear { hasImages = UIPasteboard.general.hasImages }
            .onChange(of: phase) { hasImages = UIPasteboard.general.hasImages }
            .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
                hasImages = UIPasteboard.general.hasImages
            }
    }
}

extension View {
    /// The one button that finishes what the screen is for, in the system’s own glass and color.
    @ViewBuilder func mainButton() -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
    }
}

@_spi(Apps) public extension Binding where Value == Bool {
    static func presenting<T>(_ value: Binding<T?>) -> Self {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

@_spi(Apps) public extension View {
    func failure(_ message: Binding<String?>) -> some View {
        alert("Feedback", isPresented: .presenting(message)) {
            Button("OK") {}
        } message: { Text(message.wrappedValue ?? "") }
    }
}
#endif
