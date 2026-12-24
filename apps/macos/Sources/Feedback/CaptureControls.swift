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
    // System Settings covers the display right after someone allows access.
    private var settingsInFront = false
    private var preview: Task<Void, Never>?
    private var work: Task<Void, Never>?

    // Automatic capture stays in memory until explicitly attached or confirmed.
    // Only preflight permission while opening a fresh draft.
    func suggest(target: CaptureTarget, permitted: () -> Bool = { ScreenAccess.granted },
                 screenshot: ((CaptureTarget) async throws -> Evidence?)? = nil) {
        dismissSuggestion()
        guard !active else { return }
        guard permitted() else {
            needsPermission = true
            return
        }
        let hidingSettings = settingsInFront
        settingsInFront = false
        let screenshot = screenshot ?? { target in
            try await ScreenCapture.screenshots(target.filters(hidingSettings: hidingSettings),
                                                limit: ScreenCapture.maxBytes).first
        }
        preparing = true
        preview = Task {
            guard !Task.isCancelled else { return }
            let image = try? await screenshot(target)
            guard !Task.isCancelled else { return }
            preparing = false
            guard let image else {
                notice = CGPreflightScreenCaptureAccess() ? "Screenshot unavailable. Choose Capture to try again."
                    : "Quit and reopen Feedback to finish turning on screenshots."
                return
            }
            suggestion = image
        }
    }

    /// Walks the person through System Settings, then calls `finish` with the result.
    func requestAccess(from source: CGRect? = nil,
                       guide: @MainActor (CGRect?, @escaping (Bool) -> Void) -> Void = {
                           AccessGuide.shared.present(from: $0, completion: $1)
                       },
                       finish: @escaping @MainActor (Bool) -> Void) {
        guide(source) { [weak self] granted in
            guard let self else { return }
            if granted { self.accessGranted() }
            finish(granted)
        }
    }

    func accessGranted() {
        needsPermission = false
        settingsInFront = true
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

    /// - Parameters:
    ///   - inline: Whether one picture goes into the message, where the person is writing.
    ///   - finished: Called when the capture ends, whether or not it added anything.
    func begin(_ target: CaptureTarget, video: Bool, model: Composer, inline: Bool = true,
               finished: (() -> Void)? = nil) {
        guard !active, !model.busy, model.report == nil else { return }
        notice = nil
        // The system picker needs no permission.
        if case .selection = target {} else if !ScreenAccess.granted {
            requestAccess { granted in
                let relaunching = granted && ScreenAccess.needsRelaunch
                MenuAgent.running?.returnFromSettings(granted: relaunching)
                if granted, !relaunching { self.begin(target, video: video, model: model, inline: inline, finished: finished) }
            }
            return
        }
        let hidingSettings = settingsInFront
        settingsInFront = false
        perform(model: model, inline: inline, finished: finished) {
            let filters = try await target.filters(hidingSettings: hidingSettings)
            try Task.checkCancellation()
            let limit = try model.draft.captureLimit(count: filters.count)
            if !video { return try await ScreenCapture.screenshots(filters, area: target.area, limit: limit) }
            guard #available(macOS 15, *) else { throw Problem("Choose a video file on macOS 14.") }
            return try await ScreenRecorder().record(filters, area: target.area, limit: limit) { elapsed in
                if self.seconds != elapsed { self.seconds = elapsed }
                return self.stopRequested
            } finishing: {
                self.finishing = true
            }
        }
    }

    func perform(model: Composer, inline: Bool = true, finished: (() -> Void)? = nil,
                 operation: @escaping @MainActor () async throws -> [Evidence]) {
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
                finished?()
            }
            do {
                try Task.checkCancellation()
                let files = try await operation()
                try Task.checkCancellation()
                guard model.report == nil else { return }
                try model.draft.addCaptured(files)
                if inline { model.place(files) }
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
        AccessGuide.shared.cancel()
        settingsInFront = false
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
        .menuStyle(.button).menuIndicator(.hidden)
        .help("Capture the screen")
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
    @State private var allow = NSView()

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
        } else if capture.needsPermission {
            HStack(spacing: 10) {
                Image(systemName: "camera.viewfinder").font(.system(size: 26)).foregroundStyle(.secondary)
                    .frame(width: 64).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Screen Recording").font(.callout.weight(.semibold))
                    Text("Let Feedback suggest a screenshot of what you’re reporting.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Allow") {
                    capture.requestAccess(from: allow.screenFrame) { MenuAgent.running?.returnFromSettings(granted: $0) }
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.blue)
                .background { ScreenAnchor(view: allow) }
                .help("Open System Settings to allow Screen Recording")
                Button("Not now", systemImage: "xmark") { capture.dismissSuggestion() }
                    .buttonStyle(QuietIconStyle(size: 26)).help("Not now")
            }
        } else if let notice = capture.notice {
            HStack {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { capture.begin(.currentDisplay(), video: false, model: model) }
                    .help("Capture and attach a screenshot of the current display")
            }
        }
        if !capture.active, let file = capture.automatic, let image = NSImage(data: file.bytes) {
            SuggestionRow(title: "Screenshot", detail: "Your screen when you started this draft", name: "screenshot",
                          add: { capture.addSuggestion(to: model) }, dismiss: { capture.excludeSuggestion(from: model) }) {
                Button { inspect(file) } label: {
                    Image(nsImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.separator) }
                }
                .buttonStyle(.plain)
                .help("Look closer")
                .accessibilityLabel("Enlarge screenshot preview")
            }
        }
    }
}
