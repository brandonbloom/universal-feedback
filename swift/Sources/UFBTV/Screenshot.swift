#if os(tvOS)
import UIKit

/// Pictures the app's own window. Video that plays in a system player comes out black.
@MainActor
enum Screenshot {
    static func capture() -> Data? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first, !window.bounds.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(1, 1280 / window.bounds.width)
        format.opaque = true
        var isDrawn = false
        let data = UIGraphicsImageRenderer(bounds: window.bounds, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            isDrawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        return isDrawn ? data : nil
    }
}
#endif
