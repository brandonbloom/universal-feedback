import AVKit
import SwiftUI

// ScreenCaptureKit and AVPlayer need file URLs. Keep each operation's files
// in a fresh directory accessible only to the current user.
final class CaptureDirectory {
    let url: URL
    private var termination: NSObjectProtocol?

    init() throws {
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

struct RecordingPreview: View {
    let file: Evidence
    @State private var directory: CaptureDirectory?
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        Button("Preview Recording") {
            do {
                let storage = try CaptureDirectory()
                let url = storage.url.appendingPathComponent("preview.mp4")
                try file.bytes.write(to: url, options: .withoutOverwriting)
                directory = storage
                player = AVPlayer(url: url)
            } catch { failed = true }
        }
        .alert("Could not open the recording.", isPresented: $failed) {}
        .sheet(isPresented: Binding(get: { player != nil }, set: { if !$0 { close() } })) {
            VStack(alignment: .trailing) {
                VideoPlayer(player: player).frame(width: 560, height: 340)
                Button("Done") { close() }.keyboardShortcut(.cancelAction)
            }.padding()
        }
    }

    private func close() {
        player?.pause()
        player = nil
        directory = nil
    }
}
