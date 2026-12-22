import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum CaptureTarget {
    case current(CGDirectDisplayID)
    case all
    case selection

    @MainActor static func currentDisplay() -> Self {
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) }
        let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return .current(id?.uint32Value ?? CGMainDisplayID())
    }

    @MainActor
    func filters(hidingSettings: Bool = false) async throws -> [SCContentFilter] {
        if case .selection = self { return [try await CapturePicker().select()] }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let pid = ProcessInfo.processInfo.processIdentifier
        let excluded = content.applications.filter {
            $0.processID == pid || hidingSettings && $0.bundleIdentifier == SettingsWindow.bundleID
        }
        let windows = content.windows.filter { $0.owningApplication?.processID == pid }
        let displays = content.displays.filter { display in
            if case .current(let id) = self { return display.displayID == id }
            return true
        }
        guard !displays.isEmpty else { throw Problem("Display unavailable. Choose another source.") }
        return displays.map { display in
            if excluded.isEmpty { return SCContentFilter(display: display, excludingWindows: windows) }
            return SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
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

    static func configuration(size: CGSize, scale: CGFloat, video: Bool) throws -> SCStreamConfiguration {
        let longest = max(size.width, size.height)
        guard longest.isFinite, size.width > 0, size.height > 0, scale > 0 else {
            throw Problem("Choose a visible window or display.")
        }
        let ratio = min(scale, (video ? 1920 : 4096) / longest)
        let configuration = SCStreamConfiguration()
        configuration.width = max(2, Int(size.width * ratio) / 2 * 2)
        configuration.height = max(2, Int(size.height * ratio) / 2 * 2)
        configuration.capturesAudio = false
        if #available(macOS 15, *) { configuration.captureMicrophone = false }
        configuration.showsCursor = video
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 15)
        return configuration
    }

    static func screenshots(_ filters: [SCContentFilter], limit: Int) async throws -> [Evidence] {
        var remaining = limit
        var files: [Evidence] = []
        for filter in filters {
            try Task.checkCancellation()
            let settings = try configuration(size: filter.contentRect.size, scale: CGFloat(filter.pointPixelScale), video: false)
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
            try Task.checkCancellation()
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
            else { throw Problem("Could not create a screenshot.") }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination), data.length <= remaining else {
                throw Problem("Screenshots too large. Choose a smaller capture area.")
            }
            remaining -= data.length
            files.append(try Evidence(image: data as Data, name: "Screenshot-\(UUID())"))
        }
        return files
    }
}
