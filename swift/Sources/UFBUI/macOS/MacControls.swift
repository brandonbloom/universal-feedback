#if os(macOS)
import SwiftUI

/// Sizes that the parts of a draft share, so their edges line up.
@_spi(Apps) public enum DraftLayout {
    public static let margin: CGFloat = 18
    public static let label: CGFloat = 58
    public static let row: CGFloat = 36
}

/// One labeled line above the message, as in a mail app.
@_spi(Apps) public struct FieldRow<Content: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder let content: Content

    public init(label: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 0) {
            Text(label).foregroundStyle(.secondary).frame(width: DraftLayout.label, alignment: .leading)
                .accessibilityHidden(true)
            content
            Spacer(minLength: 0)
        }
        .frame(minHeight: DraftLayout.row)
        .padding(.horizontal, DraftLayout.margin)
    }
}

@_spi(Apps) public extension View {
    /// A small icon in the content. The system shows its shape under the pointer.
    func quietIcon() -> some View { labelStyle(.iconOnly).buttonStyle(.accessoryBar).controlSize(.small) }

    /// The one button that finishes the draft, in the system’s own material and color.
    @ViewBuilder func mainButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }

    /// Puts small controls on one piece of glass, as in a window’s toolbar.
    @ViewBuilder func controlGlass() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(.primary.opacity(0.07), in: Capsule())
        }
    }

    /// Keeps the buttons in reach while the rest scrolls above them.
    func bottomControls<Controls: View>(@ViewBuilder _ controls: () -> Controls) -> some View {
        VStack(spacing: 0) {
            self
            controls()
        }
    }
}

extension View {
    /// The main button’s material, for a button with two parts.
    @ViewBuilder fileprivate func splitGlass(filled: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        if #available(macOS 26, *) {
            clipShape(shape).glassEffect(filled ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: shape)
        } else {
            clipShape(shape).background(filled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.07)), in: shape)
        }
    }
}

/// What the main button does next.
@_spi(Apps) public enum SendAction: Equatable {
    case send, sending, retry
    /// Another app or page takes over.
    case open(String, symbol: String)
    /// Where the draft can’t be sent.
    case save

    var title: LocalizedStringKey {
        switch self {
        case .send: "Send"
        case .sending: "Sending…"
        case .retry: "Retry"
        case .open(let title, _): LocalizedStringKey(title)
        case .save: "Save"
        }
    }

    var help: String {
        switch self {
        case .save: "Save a copy (⌘↩)"
        case .open(let title, _): "\(title) (⌘↩)"
        default: "Send (⌘↩)"
        }
    }

    var symbol: String {
        switch self {
        case .send, .sending: "paperplane.fill"
        case .retry: "arrow.clockwise"
        case .open(_, let symbol): symbol
        case .save: "square.and.arrow.down"
        }
    }
}

/// The one button that finishes the draft, and a menu of other ways to finish.
///
/// The system’s own split button can’t be prominent, and turning it off would take the menu with it.
/// So two buttons share one piece of its glass.
@_spi(Apps) public struct SendControl<Options: View>: View {
    let action: SendAction
    let isReady: Bool
    let perform: () -> Void
    @ViewBuilder let options: Options
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlActiveState) private var active

    public init(_ action: SendAction, isReady: Bool, perform: @escaping () -> Void, @ViewBuilder options: () -> Options) {
        self.action = action
        self.isReady = isReady
        self.perform = perform
        self.options = options()
    }

    public var body: some View {
        HStack(spacing: 0) {
            finish.buttonStyle(SplitPart(width: nil)).foregroundStyle(ink)
            if Options.self != EmptyView.self {
                Rectangle().fill(ink.opacity(0.3)).frame(width: 1, height: 16)
                Menu { options } label: {
                    Label("More options", systemImage: "chevron.down")
                        .labelStyle(.iconOnly).fontWeight(.semibold).imageScale(.small)
                }
                .menuStyle(.button).buttonStyle(SplitPart(width: 28)).menuIndicator(.hidden)
                .foregroundStyle(filled ? Color.white : Color.primary)
                .help("More options")
            }
        }
        .splitGlass(filled: filled)
        .controlSize(.large)
        .fixedSize()
    }

    /// A background window’s main button loses its color, like the system’s.
    private var filled: Bool { isReady && isEnabled && active != .inactive }
    private var ink: Color { filled ? .white : isReady ? .primary : .secondary }

    private var finish: some View {
        Button(action: perform) {
            Label {
                Text(action.title)
            } icon: {
                if action == .sending { ProgressView().controlSize(.mini) } else { Image(systemName: action.symbol) }
            }
            .labelStyle(.titleAndIcon)
        }
        .keyboardShortcut(.return, modifiers: .command)
        .help(action.help)
        .disabled(!isReady)
    }
}

/// One side of the split button. The glass behind both sides belongs to the whole.
private struct SplitPart: ButtonStyle {
    let width: CGFloat?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, width == nil ? 11 : 0)
            .frame(width: width, height: 28)
            .background(.primary.opacity(configuration.isPressed ? 0.15 : 0))
            .contentShape(Rectangle())
    }
}

/// Something that went wrong, beside the button that fixes it.
@_spi(Apps) public struct ProblemLabel: View {
    let text: String

    public init(text: String) { self.text = text }

    public var body: some View {
        Label { Text(verbatim: text).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
        }.font(.callout)
    }
}

/// Shows where dragged files land.
@_spi(Apps) public struct DropHint: View {
    let text: LocalizedStringKey

    public init(text: LocalizedStringKey = "Drop to add to your feedback") { self.text = text }

    public var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottom) {
                Text(text).font(.callout.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule()).padding(14)
            }
            .padding(6)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
#endif
