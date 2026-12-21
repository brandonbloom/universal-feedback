import SwiftUI

@MainActor @Observable
final class CaptureSession {
    private(set) var suggestion: Evidence?
    private(set) var active = false
    private(set) var seconds: Int?
    private(set) var finishing = false
    private var stopRequested = false
    private var preview: Task<Void, Never>?
    private var work: Task<Void, Never>?

    // A suggestion only lives in memory. Never ask for screen access on launch
    // or while opening a draft, and never write the suggestion into the draft.
    func suggest(target: CaptureTarget, permitted: () -> Bool = CGPreflightScreenCaptureAccess,
                 screenshot: @escaping (CaptureTarget) async throws -> Evidence? = { target in
                     try await ScreenCapture.screenshots(target.filters(), limit: ScreenCapture.maxBytes).first
                 }) {
        dismissSuggestion()
        guard !active, permitted() else { return }
        preview = Task {
            guard !Task.isCancelled, let image = try? await screenshot(target), !Task.isCancelled else { return }
            suggestion = image
            do { try await Task.sleep(for: .seconds(90)) } catch { return }
            dismissSuggestion()
        }
    }

    func dismissSuggestion() {
        preview?.cancel()
        preview = nil
        suggestion = nil
    }

    func addSuggestion(to model: Composer) {
        guard let suggestion, !model.busy, !active, model.report == nil else { return }
        do {
            try model.draft.addCaptured([suggestion])
            model.status = ""
            dismissSuggestion()
        } catch { model.status = error.localizedDescription }
    }

    func begin(_ target: CaptureTarget, video: Bool, model: Composer) {
        perform(model: model) {
            let filters = try await target.filters()
            try Task.checkCancellation()
            let limit = try model.draft.captureLimit(count: filters.count)
            if !video { return try await ScreenCapture.screenshots(filters, limit: limit) }
            guard #available(macOS 15, *) else { throw Problem("Choose a video file on macOS 14.") }
            return try await ScreenRecorder().record(filters, limit: limit) { elapsed in
                if self.seconds != elapsed { self.seconds = elapsed }
                return self.stopRequested
            } finishing: {
                self.finishing = true
            }
        }
    }

    func perform(model: Composer, operation: @escaping @MainActor () async throws -> [Evidence]) {
        guard !active, !model.busy, model.report == nil else { return }
        // A separate capture does not resolve the pending screenshot choice.
        model.status = ""
        active = true
        work = Task {
            defer {
                active = false
                seconds = nil
                finishing = false
                stopRequested = false
                work = nil
            }
            do {
                try Task.checkCancellation()
                let files = try await operation()
                try Task.checkCancellation()
                guard model.report == nil else { return }
                try model.draft.addCaptured(files)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                model.status = (error as? Problem)?.localizedDescription ??
                    "Could not capture the screen. Check Screen Recording access or choose a window."
            }
        }
    }

    func stop() { stopRequested = true }

    func cancel() { work?.cancel() }

    func reset() {
        dismissSuggestion()
        cancel()
    }
}

struct CaptureMenu: View {
    @ObservedObject var model: Composer

    var body: some View {
        Menu("Capture") {
            Menu("Screenshot") { sources(video: false) }
            if #available(macOS 15, *) {
                Menu("Record silent video · 30s max") { sources(video: true) }
            }
        }
        .fixedSize()
    }

    @ViewBuilder private func sources(video: Bool) -> some View {
        Button("Current Display") { model.capture.begin(.currentDisplay(), video: video, model: model) }
        Button("All Displays") { model.capture.begin(.all, video: video, model: model) }
        Button("Choose Windows, Apps or Display…") { model.capture.begin(.selection, video: video, model: model) }
    }
}

struct CaptureControls: View {
    @ObservedObject var model: Composer

    var body: some View {
        let capture = model.capture
        if capture.active {
            HStack {
                if capture.finishing {
                    Text("Finishing recording…")
                } else if let seconds = capture.seconds {
                    Label("Recording · \(seconds)s / \(ScreenCapture.maxSeconds)s · No audio", systemImage: "record.circle")
                        .foregroundStyle(.red).monospacedDigit()
                    Spacer()
                    Button("Stop") { capture.stop() }
                } else {
                    Text("Preparing screen capture…")
                }
                Spacer().frame(maxWidth: 8)
                Button("Cancel") { capture.cancel() }
            }
        } else if let file = capture.suggestion, let image = NSImage(data: file.bytes) {
            HStack {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 90, height: 52)
                    .accessibilityLabel("Screenshot preview")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Suggested screenshot").fontWeight(.medium)
                    Text("From when you opened this draft").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Include") { capture.addSuggestion(to: model) }
                    .accessibilityLabel("Include suggested screenshot")
                Button("Exclude") { capture.dismissSuggestion() }
                    .accessibilityLabel("Exclude suggested screenshot")
            }
        }
    }
}
