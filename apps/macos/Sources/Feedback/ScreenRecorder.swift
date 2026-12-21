import AVFoundation
import ScreenCaptureKit

@available(macOS 15, *)
@MainActor
final class ScreenRecorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    private var streams: [SCStream] = []
    private var outputs: [SCRecordingOutput] = []
    private var finished = 0
    private var failed = false

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in finished += 1 }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in failed = true }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in failed = true }
    }

    // One MP4 per display. Keep them private until ScreenCaptureKit has
    // finalized every file, then import all or none into the in-memory draft.
    func record(_ filters: [SCContentFilter], limit: Int,
                shouldStop: (Int) -> Bool, finishing: () -> Void) async throws -> [Evidence] {
        let directory = try CaptureDirectory()
        defer { withExtendedLifetime(directory) {} }
        var urls: [URL] = []
        for filter in filters {
            let configuration = try ScreenCapture.configuration(size: filter.contentRect.size,
                                                                 scale: CGFloat(filter.pointPixelScale), video: true)
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            let recording = SCRecordingOutputConfiguration()
            recording.outputURL = directory.url.appendingPathComponent("Recording-\(UUID()).mp4")
            recording.outputFileType = .mp4
            recording.videoCodecType = .h264
            let output = SCRecordingOutput(configuration: recording, delegate: self)
            try stream.addRecordingOutput(output)
            streams.append(stream)
            outputs.append(output)
            urls.append(recording.outputURL)
        }

        let start = ContinuousClock.now
        let starts = streams.map { stream in
            Task {
                do {
                    try await stream.startCapture()
                    if Task.isCancelled { try? await stream.stopCapture() }
                } catch { failed = true }
            }
        }
        defer { starts.forEach { $0.cancel() } }
        do {
            while !failed && finished == 0 {
                let elapsed = Int(start.duration(to: .now).components.seconds)
                if shouldStop(elapsed) || elapsed >= ScreenCapture.maxSeconds || byteCount >= limit { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            stop()
            throw error
        }
        stop()
        finishing()
        let deadline = ContinuousClock.now + .seconds(5)
        while !failed && finished < streams.count && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        guard !failed, finished == streams.count else { throw Problem("Recording interrupted. No files added.") }
        guard byteCount <= limit else { throw Problem("Recording too large. Try a shorter clip.") }
        return try await Task.detached { [urls] in
            var remaining = limit
            return try urls.map { url in
                let file = try SelectedFile(url: url, remaining: remaining)
                remaining -= file.size
                return try Evidence(file, isRecording: true)
            }
        }.value
    }

    private var byteCount: Int { outputs.reduce(0) { $0 + $1.recordedFileSize } }

    private func stop() {
        for stream in streams { stream.stopCapture(completionHandler: nil) }
    }
}
