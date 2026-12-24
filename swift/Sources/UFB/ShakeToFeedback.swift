#if os(iOS)
import SwiftUI
import UIKit

/// Opens feedback when someone shakes the device. Nothing changes in the app until ``start()``.
/// Keep a visible way to open feedback too.
///
/// It uses the system's own shake event, so it needs no permission and leaves the motion sensors
/// alone. If a shake would offer Undo, iOS keeps it.
///
/// In SwiftUI, use `shakeToFeedback(isEnabled:open:)` on a view instead.
@MainActor
public final class ShakeToFeedback {
    private let open: (UIWindow) -> Void

    /// - Parameter open: Gets the window that was shaken. Do nothing if feedback is already open there.
    public init(open: @escaping (UIWindow) -> Void) {
        self.open = open
    }

    /// Listen until ``stop()``, or until this object goes away.
    public func start() {
        Self.watchWindows
        Self.active.add(self)
    }

    public func stop() {
        Self.active.remove(self)
    }

    private static let active = NSHashTable<ShakeToFeedback>.weakObjects()

    /// Windows get the shakes that nothing else handled, and UIKit has no notification for them.
    /// So the first `start` wraps `UIWindow.motionEnded`, once.
    private static let watchWindows: Void = {
        typealias MotionEnded = @convention(c) (UIWindow, Selector, Int, UIEvent?) -> Void
        let selector = #selector(UIResponder.motionEnded(_:with:))
        guard let method = class_getInstanceMethod(UIWindow.self, selector) else { return }
        let original = unsafeBitCast(method_getImplementation(method), to: MotionEnded.self)
        let wrapped: @convention(block) (UIWindow, Int, UIEvent?) -> Void = { window, motion, event in
            let shaken = motion == UIEvent.EventSubtype.motionShake.rawValue && !offersUndo(window)
            original(window, selector, motion, event)
            if shaken { active.allObjects.forEach { $0.open(window) } }
        }
        class_replaceMethod(UIWindow.self, selector, imp_implementationWithBlock(wrapped),
                            method_getTypeEncoding(method))
    }()

    private static func offersUndo(_ window: UIWindow) -> Bool {
        guard UIApplication.shared.applicationSupportsShakeToEdit, UIAccessibility.isShakeToUndoEnabled,
              let undo = (firstResponder(in: window) ?? window).undoManager else { return false }
        return undo.canUndo || undo.canRedo
    }

    private static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for child in view.subviews {
            if let found = firstResponder(in: child) { return found }
        }
        return nil
    }
}

extension View {
    /// Open feedback when someone shakes the device while this view is on screen.
    ///
    /// - Parameters:
    ///   - isEnabled: Pass false to stop listening, such as from the app's own setting.
    ///   - open: Opens feedback, for example by setting the state that presents it.
    public func shakeToFeedback(isEnabled: Bool = true, open: @escaping () -> Void) -> some View {
        background(ShakeListener(isEnabled: isEnabled, open: open).accessibilityHidden(true))
    }
}

private struct ShakeListener: UIViewRepresentable {
    let isEnabled: Bool
    let open: () -> Void

    func makeUIView(context: Context) -> ShakeListenerView { ShakeListenerView() }

    func updateUIView(_ view: ShakeListenerView, context: Context) {
        view.open = open
        view.isEnabled = isEnabled
    }
}

private final class ShakeListenerView: UIView {
    var open: () -> Void = {}
    var isEnabled = false { didSet { update() } }

    /// On iPad another window's shake belongs to that window. A sheet or an alert can have its own
    /// window, so compare scenes.
    private lazy var shake = ShakeToFeedback { [weak self] shaken in
        guard let self, let scene = self.window?.windowScene, scene === shaken.windowScene else { return }
        self.open()
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        update()
    }

    private func update() {
        if isEnabled, window != nil { shake.start() } else { shake.stop() }
    }
}
#endif
