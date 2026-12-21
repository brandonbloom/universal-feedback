import SwiftUI

@MainActor @Observable
final class CaptureSession {
    private(set) var suggestion: Evidence?
    enum Choice { case automatic, included, excluded }
    private(set) var choice = Choice.automatic
    private(set) var notice: String?
    private(set) var preparing = false
    private(set) var needsPermission = false
    var automatic: Evidence? { choice == .automatic ? suggestion : nil }
    private(set) var active = false
    private(set) var seconds: Int?
    private(set) var finishing = false
    private var stopRequested = false
    private var preview: Task<Void, Never>?
    private var work: Task<Void, Never>?

    // Automatic capture stays in memory until explicitly attached or confirmed.
    // Only preflight permission while opening a fresh draft.
    func suggest(target: CaptureTarget, permitted: () -> Bool = CGPreflightScreenCaptureAccess,
                 screenshot: @escaping (CaptureTarget) async throws -> Evidence? = { target in
                     try await ScreenCapture.screenshots(target.filters(), limit: ScreenCapture.maxBytes).first
                 }) {
        dismissSuggestion()
        guard !active else { return }
        guard permitted() else {
            needsPermission = true
            notice = "Screen access unavailable. macOS may need permission again after an update."
            return
        }
        preparing = true
        preview = Task {
            guard !Task.isCancelled else { return }
            let image = try? await screenshot(target)
            guard !Task.isCancelled else { return }
            preparing = false
            guard let image else {
                notice = "Screenshot unavailable. Choose Capture to try again."
                return
            }
            suggestion = image
        }
    }

    func requestAccess(request: () -> Bool = CGRequestScreenCaptureAccess) {
        guard needsPermission else { return }
        needsPermission = !request()
        notice = needsPermission
            ? "Check Screen Recording in System Settings → Privacy & Security. Reopen Feedback if needed."
            : "Use Capture to take a screenshot. Future drafts will suggest one automatically."
    }

    #if DEBUG
    func showPreview(_ image: Evidence) { suggestion = image }
    #endif

    func dismissSuggestion() {
        preview?.cancel()
        preview = nil
        suggestion = nil
        preparing = false
        notice = nil
        needsPermission = false
        choice = .automatic
    }

    func addSuggestion(to model: Composer) {
        guard let suggestion, !model.busy, !active, model.report == nil else { return }
        guard choice != .included else { return }
        do {
            try model.draft.addCaptured([suggestion])
            model.status = ""
            choice = .included
        } catch { model.status = error.localizedDescription }
    }

    func excludeSuggestion(from model: Composer) {
        guard let suggestion, !model.busy, !active, model.report == nil else { return }
        if choice == .included { model.draft.remove(suggestion.id) }
        choice = .excluded
    }

    func begin(_ target: CaptureTarget, video: Bool, model: Composer) {
        notice = nil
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
        Menu {
            Menu("Screenshot") { sources(video: false) }
            if #available(macOS 15, *) {
                Menu("Record silent video · 30s max") { sources(video: true) }
            }
        } label: {
            Label("Capture", systemImage: "camera")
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
    let inspect: (Evidence) -> Void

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
        } else if capture.preparing {
            ProgressView("Preparing screenshot…").controlSize(.small)
        } else if let notice = capture.notice {
            HStack {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry") { capture.begin(.currentDisplay(), video: false, model: model) }
                    .help("Capture and attach a screenshot of the current display")
                if capture.needsPermission {
                    Button("Allow Screen Access…") { capture.requestAccess() }
                }
            }
        } else if let file = capture.suggestion, let image = NSImage(data: file.bytes) {
            HStack {
                Button { inspect(file) } label: {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 96, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Enlarge screenshot preview")
                VStack(alignment: .leading, spacing: 3) {
                    Text(capture.choice == .excluded ? "Screenshot excluded" : "Screenshot included")
                        .fontWeight(.medium)
                    Text(capture.choice == .automatic ? "Confirm when sending or exporting. Include to keep in drafts." :
                         "From when you opened this draft").font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Include") { capture.addSuggestion(to: model) }
                    .disabled(capture.choice == .included)
                    .accessibilityLabel("Include suggested screenshot")
                Button("Exclude") { capture.excludeSuggestion(from: model) }
                    .disabled(capture.choice == .excluded)
                    .accessibilityLabel("Exclude suggested screenshot")
            }
            .padding(12)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
