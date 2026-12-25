import SwiftUI

/// Sizes that the parts of a draft share, so their edges line up.
enum DraftLayout {
    static let margin: CGFloat = 18
    static let label: CGFloat = 58
    static let row: CGFloat = 36
}

/// One labeled line above the message, as in a mail app.
struct FieldRow<Content: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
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

extension View {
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

    /// The main button’s material, for a button with two parts.
    @ViewBuilder fileprivate func splitGlass(filled: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        if #available(macOS 26, *) {
            clipShape(shape).glassEffect(filled ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: shape)
        } else {
            clipShape(shape).background(filled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.07)), in: shape)
        }
    }

    /// Keeps the buttons in reach while the rest scrolls above them.
    func bottomControls<Controls: View>(@ViewBuilder _ controls: () -> Controls) -> some View {
        VStack(spacing: 0) {
            self
            controls()
        }
    }

    /// The surface of a panel that floats over other windows.
    @ViewBuilder func floatingPanel(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26, *) {
            // Glass casts a shadow of its own, which the window’s edge would cut into a square outline.
            glassEffect(.regular, in: shape).clipShape(shape)
        } else {
            background(.regularMaterial, in: shape).overlay { shape.strokeBorder(.primary.opacity(0.14)) }
        }
    }
}

/// Scrolls content that keeps its width when the scroll bar comes and goes.
///
/// A picture’s height follows its width. Where scroll bars take up space, a bar that appears could
/// change the height enough to hide the bar again, and AppKit stops an app whose layout never settles.
struct SteadyScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var bar = Self.barWidth

    private static var barWidth: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    var body: some View {
        GeometryReader { space in
            ScrollView {
                content.frame(width: max(0, space.size.width - bar), alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            bar = Self.barWidth
        }
    }
}

/// The one button that finishes the draft, and a menu of other ways to finish.
/// Where the draft can’t be sent, it saves a copy instead.
///
/// The system’s own split button can’t be prominent, and turning it off would take the menu with it.
/// So two buttons share one piece of its glass.
struct SendControl<Options: View>: View {
    @ObservedObject var model: Composer
    /// Set when saving is the way to finish this draft.
    let save: (() -> Void)?
    let send: () -> Void
    @ViewBuilder let options: Options
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlActiveState) private var active

    private var sending: Bool { model.busy && model.destination != nil }
    private var title: LocalizedStringKey {
        sending ? "Sending…" : save != nil ? "Save" : model.email != nil ? "Open Email" : model.destination == nil ? "Send" : "Retry"
    }
    private var symbol: String {
        save != nil ? "square.and.arrow.down" : model.email != nil ? "envelope.fill" : model.destination == nil ? "paperplane.fill" : "arrow.clockwise"
    }

    private var off: Bool { save == nil ? !model.canSend : !model.canSave }

    var body: some View {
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
    private var filled: Bool { !off && isEnabled && active != .inactive }
    private var ink: Color { filled ? .white : off ? .secondary : .primary }

    private var finish: some View {
        Button(action: save ?? send) {
            Label {
                Text(title)
            } icon: {
                if sending { ProgressView().controlSize(.mini) } else { Image(systemName: symbol) }
            }
            .labelStyle(.titleAndIcon)
        }
        .keyboardShortcut(.return, modifiers: .command)
        .help(save != nil ? "Save a copy (⌘↩)" : model.email != nil ? "Open Email (⌘↩)" : "Send (⌘↩)")
        .disabled(off)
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

/// Something the draft could include, with the choice beside it.
struct SuggestionRow<Picture: View>: View {
    let title: String
    /// Where it comes from, as a tip.
    let detail: LocalizedStringKey
    /// What the buttons call it, such as “screenshot”.
    let name: String
    let add: () -> Void
    let dismiss: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        HStack(spacing: 10) {
            picture.frame(width: 64, height: 40)
            Text(verbatim: title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                .help(detail)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                Button("Add \(name)", systemImage: "plus", action: add).help("Add \(name)")
                Button("Dismiss \(name)", systemImage: "xmark", action: dismiss).help("Dismiss \(name)")
            }
            .quietIcon()
        }
    }
}

extension CGSize {
    /// The windows’ first sizes. After that they open the way the person left them.
    static let draftWindow = CGSize(width: 720, height: 640)
    static let feedbackWindow = CGSize(width: 1060, height: 700)
    static let settingsWindow = CGSize(width: 780, height: 540)
}

extension NSWindow {
    /// A window whose SwiftUI content supplies the toolbar.
    /// - Parameter name: Remembers the size and place that the person chooses.
    convenience init<Content: View>(feedback content: Content, title: String, size: CGSize, name: String? = nil) {
        let hosting = NSHostingController(rootView: content)
        hosting.sceneBridgingOptions = [.toolbars]
        self.init(contentViewController: hosting)
        self.title = title
        toolbarStyle = .unified
        isReleasedWhenClosed = false
        let room = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.insetBy(dx: 20, dy: 40).size ?? size
        setContentSize(CGSize(width: min(size.width, room.width), height: min(size.height, room.height)))
        center()
        if let name {
            setFrameUsingName(name)
            setFrameAutosaveName(name)
        }
    }
}
