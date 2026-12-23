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

/// An icon that shows its shape only under the pointer.
struct QuietIconStyle: ButtonStyle {
    var size: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        Quiet(configuration: configuration, size: size)
    }

    private struct Quiet: View {
        @Environment(\.isEnabled) private var enabled
        let configuration: Configuration
        let size: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .foregroundStyle(hovering && enabled ? .primary : .secondary)
                .frame(width: size, height: size)
                .background(.primary.opacity(!enabled ? 0 : configuration.isPressed ? 0.15 : hovering ? 0.08 : 0),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// The one button that finishes the draft. It can carry a menu of other ways to finish.
/// Where the draft can’t be sent, it saves a bundle instead.
struct SendControl<Options: View>: View {
    @Environment(\.colorScheme) private var colors
    @ObservedObject var model: Composer
    /// Set when saving is the way to finish this draft.
    let save: (() -> Void)?
    let send: () -> Void
    @ViewBuilder let options: Options

    private var sending: Bool { model.busy && model.destination != nil }
    /// Work in progress keeps its color. Only a draft that can’t go anywhere turns gray.
    private var lit: Bool { ready || model.busy }
    private var ready: Bool { save == nil ? model.canSend : model.canSave }
    private var title: LocalizedStringKey {
        sending ? "Sending…" : save != nil ? "Save Bundle…" : model.email != nil ? "Open Email" : model.destination == nil ? "Send" : "Retry"
    }
    private var symbol: String {
        save != nil ? "square.and.arrow.down" : model.email != nil ? "envelope.fill" : model.destination == nil ? "paperplane.fill" : "arrow.clockwise"
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: save ?? send) {
                HStack(spacing: 7) {
                    if sending {
                        ProgressView().controlSize(.mini).environment(\.colorScheme, colors == .dark ? .light : .dark)
                            .frame(width: 16)
                    } else {
                        Image(systemName: symbol).frame(width: 16).accessibilityHidden(true)
                    }
                    Text(title)
                }
                .fontWeight(.semibold)
                .padding(.horizontal, 14)
            }
            .buttonStyle(SendSegmentStyle())
            .keyboardShortcut(.return, modifiers: .command)
            .help(save != nil ? "Save Bundle (⌘↩)" : model.email != nil ? "Open Email (⌘↩)" : "Send (⌘↩)")
            .disabled(!ready)
            if Options.self != EmptyView.self {
                Rectangle().fill(ink.opacity(0.25)).frame(width: 1, height: 18)
                Menu { options } label: {
                    Label("More options", systemImage: "chevron.down")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 30)
                }
                .menuStyle(.button)
                .buttonStyle(SendSegmentStyle())
                .menuIndicator(.hidden)
                .help("More options")
            }
        }
        .foregroundStyle(ink)
        .background(lit ? AnyShapeStyle(colors.feedbackForeground) : AnyShapeStyle(.primary.opacity(0.08)))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: lit)
    }

    private var ink: Color { lit ? colors.feedbackBackground : .secondary }
}

private struct SendSegmentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Segment(configuration: configuration) }

    private struct Segment: View {
        @Environment(\.isEnabled) private var enabled
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .frame(height: 32)
                .contentShape(Rectangle())
                .background(.gray.opacity(!enabled ? 0 : configuration.isPressed ? 0.45 : hovering ? 0.25 : 0))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// Something the draft could include, with the choice beside it.
struct SuggestionRow<Picture: View>: View {
    let title: String
    let detail: LocalizedStringKey
    /// What the buttons call it, such as “screenshot”.
    let name: String
    let add: () -> Void
    let dismiss: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        HStack(spacing: 10) {
            picture.frame(width: 64, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                Button("Add \(name)", systemImage: "plus", action: add).help("Add \(name)")
                Button("Dismiss \(name)", systemImage: "xmark", action: dismiss).help("Dismiss \(name)")
            }
            .buttonStyle(QuietIconStyle(size: 26))
        }
    }
}

extension CGSize {
    /// The windows’ first sizes. After that they open the way the person left them.
    static let draftWindow = CGSize(width: 720, height: 640)
    static let feedbackWindow = CGSize(width: 1060, height: 700)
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
