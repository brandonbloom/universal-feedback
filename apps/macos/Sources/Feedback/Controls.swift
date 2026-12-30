import SwiftUI
@_spi(Apps) import UFBUI

extension View {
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

extension SendControl {
    /// - Parameter save: Set when saving is the way to finish this draft.
    @MainActor init(model: Composer, save: (() -> Void)?, send: @escaping () -> Void, @ViewBuilder options: () -> Options) {
        let action: SendAction = model.busy && model.destination != nil ? .sending : save != nil ? .save
            : model.handover.map { .open($0.action, symbol: $0.symbol) } ?? (model.destination == nil ? .send : .retry)
        self.init(action, isReady: save == nil ? model.canSend : model.canSave, perform: save ?? send, options: options)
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
