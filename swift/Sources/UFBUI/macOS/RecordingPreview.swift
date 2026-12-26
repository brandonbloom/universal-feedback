#if os(macOS)
import AVKit
import SwiftUI

// ScreenCaptureKit and AVPlayer need file URLs. Keep each operation's files
// in a fresh directory accessible only to the current user.
@_spi(Apps) public final class CaptureDirectory {
    public let url: URL
    private var termination: NSObjectProtocol?

    public init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        termination = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [url] _ in try? FileManager.default.removeItem(at: url) }
    }

    deinit {
        if let termination { NotificationCenter.default.removeObserver(termination) }
        try? FileManager.default.removeItem(at: url)
    }
}

@_spi(Apps) public struct RecordingPreview<File: DraftFile>: View {
    let file: File
    @Environment(\.dismiss) private var dismiss
    @State private var directory: CaptureDirectory?
    @State private var player: AVPlayer?
    @State private var failed = false

    public init(file: File) { self.file = file }

    public var body: some View {
        VStack(alignment: .trailing) {
            Group {
                if failed { Text("Could not open the recording.") }
                else { VideoPlayer(player: player) }
            }.frame(width: 560, height: 340)
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding()
        .onAppear {
            do {
                let storage = try CaptureDirectory()
                let url = storage.url.appendingPathComponent("preview.mp4")
                try file.bytes.write(to: url, options: .withoutOverwriting)
                directory = storage
                player = AVPlayer(url: url)
            } catch { failed = true }
        }
        .onDisappear {
            player?.pause()
            player = nil
            directory = nil
        }
    }
}
#endif
