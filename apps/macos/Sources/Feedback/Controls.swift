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

    /// Keeps the draft’s buttons in reach while the rest scrolls under them.
    @ViewBuilder func bottomControls<Controls: View>(@ViewBuilder _ controls: () -> Controls) -> some View {
        if #available(macOS 26, *) {
            safeAreaBar(edge: .bottom, spacing: 0, content: controls)
        } else {
            VStack(spacing: 0) {
                self
                Divider()
                controls()
            }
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

/// The one button that finishes the draft, and a menu of other ways to finish.
/// Where the draft can’t be sent, it saves a copy instead.
///
/// The system’s own split button can’t be prominent, and turning it off would take the menu with it.
/// So these are two system controls.
struct SendControl<Options: View>: View {
    @ObservedObject var model: Composer
    /// Set when saving is the way to finish this draft.
    let save: (() -> Void)?
    let send: () -> Void
    @ViewBuilder let options: Options

    private var sending: Bool { model.busy && model.destination != nil }
    private var title: LocalizedStringKey {
        sending ? "Sending…" : save != nil ? "Save" : model.email != nil ? "Open Email" : model.destination == nil ? "Send" : "Retry"
    }
    private var symbol: String {
        save != nil ? "square.and.arrow.down" : model.email != nil ? "envelope.fill" : model.destination == nil ? "paperplane.fill" : "arrow.clockwise"
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: save ?? send) {
                Label {
                    Text(title)
                } icon: {
                    if sending { ProgressView().controlSize(.mini) } else { Image(systemName: symbol) }
                }
                .labelStyle(.titleAndIcon)
            }
            .mainButton()
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .help(save != nil ? "Save a copy (⌘↩)" : model.email != nil ? "Open Email (⌘↩)" : "Send (⌘↩)")
            .disabled(save == nil ? !model.canSend : !model.canSave)
            if Options.self != EmptyView.self {
                Menu { options } label: {
                    Label("More options", systemImage: "chevron.down")
                        .labelStyle(.iconOnly).fontWeight(.semibold).imageScale(.small)
                        .frame(width: 28, height: 28).contentShape(Circle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .controlGlass()
                .help("More options")
            }
        }
        .fixedSize()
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
