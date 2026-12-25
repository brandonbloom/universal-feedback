import SwiftUI

/// Pictures the app’s own window. It asks for no permission and sees nothing of other apps.
@MainActor enum Screenshot {
    #if os(iOS)
    static func capture() -> Data? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first, !window.bounds.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(2, window.screen.scale)
        format.opaque = true
        var isDrawn = false
        let data = UIGraphicsImageRenderer(bounds: window.bounds, format: format).pngData { _ in
            isDrawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        return isDrawn ? data : nil
    }
    #else
    static func capture() -> Data? {
        // The frame view has the title bar too.
        guard let window = NSApp?.keyWindow ?? NSApp?.mainWindow, let view = window.contentView?.superview ?? window.contentView,
              let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture.representation(using: .png, properties: [:])
    }
    #endif
}
