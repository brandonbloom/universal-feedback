#if DEBUG
import SwiftUI
import UFB

/// Every screen with made-up feedback, to try by hand next to the real app.
///
/// It keeps nothing and sends nothing. It also leaves the menu bar, the shortcut, saved drafts and
/// screen access alone, so it can run while the real app is open.
///
///     swift run --package-path apps/macos Feedback -UFBSamples YES
@MainActor
final class Samples: NSObject, NSWindowDelegate {
    static let shared = Samples()
    static var requested: Bool {
        // A bundle made for trying things out says so itself.
        UserDefaults.standard.bool(forKey: "UFBSamples") || Bundle.main.object(forInfoDictionaryKey: "UFBSamples") as? Bool == true
    }

    enum Screen: String, CaseIterable {
        case new = "New feedback"
        case pictures = "Draft with a picture"
        case github = "A place it can’t send to"
        case email = "Email"
        case failed = "Delivery that failed"
        case quick = "Quick Feedback"
        case sent = "Feedback window"

        var symbol: String {
            switch self {
            case .new: "square.and.pencil"
            case .pictures: "photo"
            case .github: "exclamationmark.circle"
            case .email: "envelope"
            case .failed: "arrow.clockwise"
            case .quick: "bolt"
            case .sent: "tray.full"
            }
        }
    }

    private let quick = QuickFeedback()
    private var windows: [Screen: NSWindow] = [:]
    private lazy var picker: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SamplePicker { [weak self] in self?.open($0) }))
        window.title = "Feedback Samples"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }()

    func start() {
        NSApp.setActivationPolicy(.regular)
        if UserDefaults.standard.bool(forKey: "UFBSampleDark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        picker.center()
        let names = UserDefaults.standard.string(forKey: "UFBSampleScreen").map { [$0] } ?? []
        if names.isEmpty { picker.makeKeyAndOrderFront(nil) }
        names.compactMap(Screen.init).forEach(open)
        NSApp.activate(ignoringOtherApps: true)
        // SwiftUI opens its empty Settings scene at some point after the app gets a Dock icon.
        Task {
            for _ in 0..<40 {
                for window in NSApp.windows where window.isVisible && window.title.hasSuffix("Settings") { window.close() }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== closing }
        if closing === picker { NSApp.terminate(nil) }
    }

    func open(_ screen: Screen) {
        if let window = windows[screen] { return window.makeKeyAndOrderFront(nil) }
        let close: () -> Void = { [weak self] in self?.windows[screen]?.close() }
        if screen == .quick { return openQuick(Self.composer(.quick)) }
        let window: NSWindow
        switch screen {
        case .sent:
            let history = HistorySelection()
            history.entries = Self.history
            let composer = Self.composer(.new)
            composer.draftEntries = [
                DraftEntry(id: composer.localID, title: "Search results appear twice", modified: Date().addingTimeInterval(-1500),
                           retry: false, fileCount: 0),
                DraftEntry(id: UUID(), title: "Collection page won’t load", modified: Date().addingTimeInterval(-90_000),
                           retry: true, fileCount: 1)
            ]
            window = NSWindow(feedback: HistoryView(history: history, composer: composer, openDraft: { [weak self] in self?.open(.new) },
                                                    connection: .sample), title: "Feedback", size: NSSize(width: 780, height: 500))
        default:
            window = editor(Self.composer(screen), close: close)
        }
        show(window, as: screen)
    }

    private func editor(_ model: Composer, close: @escaping () -> Void) -> NSWindow {
        NSWindow(feedback: Editor(model: model, connection: .sample, compact: { [weak self] in
            close()
            self?.openQuick(model)
        }, dismiss: close), title: "New Feedback", size: NSSize(width: 580, height: 540))
    }

    private func show(_ window: NSWindow, as screen: Screen) {
        window.isReleasedWhenClosed = false
        window.delegate = self
        windows[screen] = window
        window.makeKeyAndOrderFront(nil)
    }

    /// The real form, over a made-up desktop on every display.
    private func openQuick(_ model: Composer) {
        quick.connection = .sample
        quick.sample = { NSScreen.screens.compactMap(FrozenScreen.sample) }
        quick.expand = { [weak self] model in
            guard let self else { return }
            windows[.quick]?.close()
            show(editor(model) { [weak self] in self?.windows[.quick]?.close() }, as: .quick)
        }
        quick.open(model)
    }

    private static func composer(_ screen: Screen) -> Composer {
        let model = Composer()
        // Nothing listens here, and the sample connection never leaves the app anyway.
        model.configureReceiver(port: "9", approval: nil)
        model.mailApp = SampleMail()
        model.recentAddresses = { ["sam@example.org", "alex@example.org", "support@shop.example"] }
        switch screen {
        case .pictures, .email:
            model.draft.message = "I filtered the list and opened a result."
            try! model.draft.addImage(sampleScreenshot(rows: 2))
            model.draft.place(model.draft.files[0], at: nil)
            model.draft.setText("Then I went back, and every result was there again.", after: model.draft.files[0].id)
            model.draft.title = FeedbackTitle(text: "Search filters reset on return", generated: true)
            if screen == .email { model.email = "sam@example.org" }
        case .github:
            model.enterDestination("github.com/example/catalog/issues")
            model.finishDestination()
            model.draft.message = "The search results disappear when I go back."
        case .failed:
            model.draft.message = "Search loses my filters when I go back to the results."
            model.draft.title = FeedbackTitle(text: "Search filters reset on return")
            model.draft.app = SelectedApp(name: "Sample Catalog", version: "2.1.0")
            model.review()
            model.destination = LocalReceiver.endpoint(port: model.port)
            model.status = "Delivery unconfirmed. Check the receiver and retry."
        default: break
        }
        if screen == .new || screen == .pictures {
            model.suggestion = SelectedApp(name: "Sample Catalog", version: "2.1.0")
            model.capture.showPreview(try! Evidence(image: sampleScreenshot(rows: 2), name: "Sample"))
        }
        return model
    }

    private static var history: [SentFeedback] {
        func sent(_ title: String, _ message: String, ago: TimeInterval, email: String? = nil) -> SentFeedback {
            let draft = Draft(title: FeedbackTitle(text: title), message: message)
            var entry = SentFeedback(try! draft.review(), at: Date().addingTimeInterval(-ago), email: email)
            if email == nil { entry.report = URL(string: "http://127.0.0.1:9/reports/1") }
            return entry
        }
        return [sent("Search filters reset on return", "Search loses my filters when I go back to the results.", ago: 7200),
                sent("Checkout button hidden", "The checkout button is under the keyboard on my phone.", ago: 100_000, email: "support@shop.example"),
                sent("Results scroll position", "The results list scrolls back to the top.", ago: 400_000)]
    }
}

private struct SamplePicker: View {
    let open: (Samples.Screen) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Made-up feedback to try the screens. Nothing is saved or sent.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                ForEach(Samples.Screen.allCases, id: \.self) { screen in
                    Button { open(screen) } label: {
                        Label(screen.rawValue, systemImage: screen.symbol).frame(maxWidth: .infinity, alignment: .leading)
                    }.controlSize(.large)
                }
            }
        }.padding(20).frame(width: 300)
    }
}

extension FrozenScreen {
    /// A plain desktop with one app window.
    @MainActor static func sample(_ screen: NSScreen) -> FrozenScreen? {
        guard let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
              let app = NSBitmapImageRep(data: sampleScreenshot(rows: 6))?.cgImage else { return nil }
        let size = screen.frame.size, scale = screen.backingScaleFactor
        let window = CGRect(x: (size.width - 810) / 2, y: 90, width: 810, height: CGFloat(app.height))
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(srgbRed: 0.55, green: 0.67, blue: 0.74, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.draw(app, in: CGRect(x: window.minX, y: size.height - window.maxY, width: window.width, height: window.height))
        return context.makeImage().map {
            FrozenScreen(display: display, size: size, image: $0,
                         windows: [ScreenWindow(id: 1, app: "Sample Tasks", pid: 1, frame: window)])
        }
    }
}

private struct SampleMail: MailApp {
    var takesFiles: Bool { true }
    func open(_ email: EmailMessage) async throws { try await Task.sleep(for: .milliseconds(600)) }
}

private extension Connection {
    /// Answers like a receiver, slowly enough to see.
    static let sample = Connection { request in
        try await Task.sleep(for: .milliseconds(700))
        let post = request.httpMethod == "POST"
        let body = post ? ##"{"ref": "#13", "report": "/reports/13"}"##
            : request.url?.path.hasPrefix("/reports") == true ? """
                {"report": "/reports/1", "received": "2026-12-23T18:04:00Z", "ref": "#12", "status": "Fixed in 2.5", "messages": [
                {"from": "team", "text": "Thanks! Your filters now stay when you go back."}]}
                """ : #"{"send": {"url": "/feedback"}}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: post ? 201 : 200, httpVersion: nil, headerFields: nil)!)
    }
}
#endif
