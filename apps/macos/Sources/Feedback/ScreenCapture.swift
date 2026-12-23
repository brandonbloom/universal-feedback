import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum CaptureTarget {
    case current(CGDirectDisplayID)
    case all
    case selection
    case window(CGWindowID)
    /// Part of a display, in points from its top left.
    case area(CGDirectDisplayID, CGRect)

    var area: CGRect? {
        if case .area(_, let area) = self { return area }
        return nil
    }

    @MainActor static func currentDisplay() -> Self {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) }
        let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return .current(id?.uint32Value ?? CGMainDisplayID())
    }

    @MainActor
    func filters(hidingSettings: Bool = false) async throws -> [SCContentFilter] {
        if case .selection = self { return [try await CapturePicker().select()] }
        if case .window(let id) = self {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { $0.windowID == id }) else {
                throw Problem("That window is gone. Choose another one.")
            }
            return [SCContentFilter(desktopIndependentWindow: window)]
        }
        let displays = try await Self.displays(hidingSettings: hidingSettings).filter { display in
            switch self {
            case .current(let id), .area(let id, _): return display.id == id
            default: return true
            }
        }
        guard !displays.isEmpty else { throw Problem("Display unavailable. Choose another source.") }
        return displays.map(\.filter)
    }

    /// Every display without this app.
    @MainActor
    static func displays(hidingSettings: Bool) async throws -> [(id: CGDirectDisplayID, filter: SCContentFilter)] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let pid = ProcessInfo.processInfo.processIdentifier
        let excluded = content.applications.filter {
            $0.processID == pid || hidingSettings && $0.bundleIdentifier == SettingsWindow.bundleID
        }
        let windows = content.windows.filter { $0.owningApplication?.processID == pid }
        return content.displays.map { display in
            let filter = excluded.isEmpty ? SCContentFilter(display: display, excludingWindows: windows)
                : SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
            return (display.displayID, filter)
        }
    }
}

@MainActor
private final class CapturePicker: NSObject, SCContentSharingPickerObserver {
    private var selection: CheckedContinuation<SCContentFilter, Error>?

    func select() async throws -> SCContentFilter {
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .multipleWindows, .singleApplication,
                                             .multipleApplications, .singleDisplay]
        configuration.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
        configuration.allowsChangingSelectedContent = false
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        defer {
            picker.remove(self)
            picker.isActive = false
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                selection = continuation
                picker.present()
            }
        } onCancel: {
            Task { @MainActor in self.complete(.failure(CancellationError())) }
        }
    }

    private func complete(_ result: Result<SCContentFilter, Error>) {
        selection?.resume(with: result)
        selection = nil
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in complete(.failure(CancellationError())) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                                          for stream: SCStream?) {
        Task { @MainActor in complete(.success(filter)) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in complete(.failure(Problem("Could not open the screen picker."))) }
    }
}

enum ScreenCapture {
    static let maxBytes = 64 << 20
    static let maxSeconds = 30
    static let maxPixels = 4096

    static func configuration(size: CGSize, scale: CGFloat, video: Bool) throws -> SCStreamConfiguration {
        let longest = max(size.width, size.height)
        guard longest.isFinite, size.width > 0, size.height > 0, scale > 0 else {
            throw Problem("Choose a visible window or display.")
        }
        let ratio = min(scale, CGFloat(video ? 1920 : maxPixels) / longest)
        let configuration = SCStreamConfiguration()
        configuration.width = max(2, Int(size.width * ratio) / 2 * 2)
        configuration.height = max(2, Int(size.height * ratio) / 2 * 2)
        configuration.capturesAudio = false
        if #available(macOS 15, *) { configuration.captureMicrophone = false }
        configuration.showsCursor = video
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 15)
        return configuration
    }

    static func configuration(for filter: SCContentFilter, area: CGRect?, video: Bool) throws -> SCStreamConfiguration {
        let settings = try configuration(size: area?.size ?? filter.contentRect.size,
                                         scale: CGFloat(filter.pointPixelScale), video: video)
        if let area { settings.sourceRect = area }
        return settings
    }

    /// A PNG of the image, scaled down if it is larger than a screenshot may be.
    static func picture(_ image: CGImage) throws -> Evidence {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw Problem("Could not create a screenshot.") }
        // The limit would also enlarge a smaller image.
        let scaling = max(image.width, image.height) > maxPixels ? [kCGImageDestinationImageMaxPixelSize: maxPixels] : [:]
        CGImageDestinationAddImage(destination, image, scaling as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Problem("Could not create a screenshot.") }
        return try Evidence(image: data as Data, name: "Screenshot-\(UUID())")
    }

    static func screenshots(_ filters: [SCContentFilter], area: CGRect? = nil, limit: Int) async throws -> [Evidence] {
        var remaining = limit
        var files: [Evidence] = []
        for filter in filters {
            try Task.checkCancellation()
            let settings = try configuration(for: filter, area: area, video: false)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
            try Task.checkCancellation()
            let file = try picture(image)
            guard file.bytes.count <= remaining else {
                throw Problem("Screenshots too large. Choose a smaller capture area.")
            }
            remaining -= file.bytes.count
            files.append(file)
        }
        return files
    }
}
