#if DEBUG
import ImageIO
import SwiftUI
import UFB
import UFBCommands
@_spi(Apps) import UFBUI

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
        case github = "GitHub issue"
        case website = "A place it can’t send to"
        case email = "Email"
        case checks = "Questions at Send"
        case failed = "Delivery that failed"
        case quick = "Quick Feedback"
        case sent = "Feedback window"
        case settings = "Settings"

        var symbol: String {
            switch self {
            case .new: "square.and.pencil"
            case .pictures: "photo"
            case .github: "smallcircle.filled.circle"
            case .website: "exclamationmark.circle"
            case .email: "envelope"
            case .checks: "questionmark.bubble"
            case .failed: "arrow.clockwise"
            case .quick: "bolt"
            case .sent: "tray.full"
            case .settings: "gearshape"
            }
        }
    }

    private let quick = QuickFeedback()
    private var windows: [Screen: NSWindow] = [:]
    private let history = HistorySelection()
    /// The draft of the feedback window, while it is in a window of its own.
    private var popped: NSWindow?
    private lazy var settings: NSWindow = {
        NSWindow(feedback: SettingsView(choices: Self.choices, github: .sample, plugins: DestinationPlugin.macPlugins), title: "Sample settings", size: .settingsWindow)
    }()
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
        if closing === popped {
            popped = nil
            history.elsewhere = nil
        }
        windows = windows.filter { $0.value !== closing }
        if closing === picker { NSApp.terminate(nil) }
    }

    func open(_ screen: Screen) {
        if let window = windows[screen] { return window.makeKeyAndOrderFront(nil) }
        let close: () -> Void = { [weak self] in self?.windows[screen]?.close() }
        if screen == .quick { return openQuick(Self.composer(.quick)) }
        if screen == .settings { return settings.makeKeyAndOrderFront(nil) }
        let window: NSWindow
        switch screen {
        case .sent:
            window = NSWindow(feedback: feedbackWindow(), title: "Feedback", size: .feedbackWindow)
        default:
            window = editor(Self.composer(screen), close: close)
        }
        show(window, as: screen)
    }

    private func editor(_ model: Composer, close: @escaping () -> Void) -> NSWindow {
        NSWindow(feedback: Editor(model: model, connection: .sample, compact: { [weak self] in
            close()
            self?.openQuick(model)
        }, settings: { [weak self] in self?.settings.makeKeyAndOrderFront(nil) }, dismiss: close), title: "New Feedback", size: .draftWindow)
    }

    private func feedbackWindow() -> HistoryView {
        let composer = Self.composer(.new)
        let picture = try! Evidence(image: sampleScreenshot(rows: 3), name: "Results")
        history.entries = Self.history(picture)
        history.questions = Set(history.entries.suffix(1).map(\.id))
        history.writing = false
        let folder = URL.temporaryDirectory.appendingPathComponent("Feedback Samples")
        try? FileManager.default.removeItem(at: folder)
        let sent = SentStore(directory: folder.appendingPathComponent("Sent"))
        history.sent = sent
        composer.didSend = { [history, weak composer] reviewed, delivery in
            let entry = SentFeedback(reviewed, delivery: delivery, address: composer?.external?.url)
            history.entries.insert(entry, at: 0)
            history.show(entry.id)
            Task {
                try? await sent.keep(reviewed.draft, for: entry.id)
                history.refresh += 1
            }
        }
        let replying = Replying(composer: Self.composer(.sent), store: DraftStore(directory: folder.appendingPathComponent("Answers")),
                                leftOut: LeftOutStore(directory: folder.appendingPathComponent("Unsent")))
        replying.composer.didSend = { [history] reviewed, _ in
            guard let report = replying.composer.question, let index = history.entries.firstIndex(where: { $0.id == report.report }) else { return }
            let reply = SentReply(id: reviewed.report.id, message: reviewed.draft.message, files: reviewed.draft.files.map(\.info.name))
            history.entries[index].replies = (history.entries[index].replies ?? []) + [reply]
            history.questions.remove(report.report)
            SampleReplies.shared.add(reply, to: report.address.path)
            Task {
                try? await sent.keep(reviewed.draft, for: reply.id)
                try? await replying.leftOut.remove(reviewed.draft, from: report.report)
                history.refresh += 1
            }
        }
        Task {
            if let asked = history.entries.last {
                try? await sent.keep(Draft(files: [picture]), for: asked.id)
                history.refresh += 1
                try? await replying.leftOut.keep(LeftOut(screenshot: try? Evidence(image: sampleScreenshot(rows: 3), name: "Screenshot"),
                                                         app: SelectedApp(name: "Sample Catalog", version: "2.1.0")), for: asked.id)
            }
            // Drafts here are real files, so switching between them works. The folder is replaced each time.
            let store = DraftStore(directory: folder.appendingPathComponent("Drafts")), current = UUID()
            var second = Draft(title: FeedbackTitle(text: "Collection page won’t load"), message: "It stays blank after I sign in.")
            try second.addImage(sampleScreenshot(rows: 2))
            try store.save(second, id: UUID(), port: composer.port)
            try store.save(Draft(title: FeedbackTitle(text: "Search results appear twice"), message: "Every result is in the list two times."),
                           id: current, port: composer.port)
            try store.select(current)
            await composer.restoreDrafts(from: store)
            composer.cursor.focus = MessagePosition(offset: .max)
            history.writing = true
        }
        return HistoryView(history: history, composer: composer, replying: replying, actions: DraftActions(
            popOut: { [weak self] in self?.popOut(composer) },
            bringBack: { [weak self] in self?.popped?.close() },
            compact: { [weak self] in self?.openQuick(composer) },
            settings: { [weak self] in self?.settings.makeKeyAndOrderFront(nil) }), connection: .sample)
    }

    private func popOut(_ model: Composer) {
        guard !quick.isOpen else { return quick.focus() }
        if popped == nil {
            popped = editor(model) { [weak self] in self?.popped?.close() }
            popped?.delegate = self
        }
        history.elsewhere = .window
        model.cursor.focus = model.cursor.position
        popped?.makeKeyAndOrderFront(nil)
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
        // Only the feedback window’s own draft has files.
        quick.didMove = { [weak self] in
            guard let self, quick.model?.library != nil || history.elsewhere == .quick else { return }
            history.elsewhere = quick.isOpen ? .quick : nil
        }
        quick.expand = { [weak self] model in
            guard let self else { return }
            if model.library != nil { return open(.sent) }
            windows[.quick]?.close()
            show(editor(model) { [weak self] in self?.windows[.quick]?.close() }, as: .quick)
        }
        quick.open(model)
    }

    private static let choices = Choices.sample

    private static func composer(_ screen: Screen) -> Composer {
        let model = Composer()
        // Nothing listens here, and the sample connection never leaves the app anyway.
        model.configureReceiver(port: "9", approval: nil)
        model.takers = [.email: SampleTaker(), .github: SampleTaker(real: IssuePage())]
        model.choices = choices
        model.github = .sample
        switch screen {
        case .pictures, .email:
            model.draft.message = "I filtered the list and opened a result."
            try! model.draft.addImage(sampleScreenshot(rows: 2))
            model.draft.place(model.draft.files[0], at: nil)
            model.draft.setText("Then I went back, and every result was there again.", after: model.draft.files[0].id)
            model.draft.title = FeedbackTitle(text: "Search filters reset on return", generated: true)
            let picture = model.draft.files[0].id
            if screen == .pictures {
                model.draft.notes = [FileNote(file: picture, comment: "This row shows up twice.", x: 0.62, y: 0.6),
                                     FileNote(file: picture, comment: "The filter I chose is gone.", x: 0.5, y: 0.35),
                                     FileNote(file: picture, comment: "It happens on every search.")]
            }
            if screen == .email { model.email = "sam@example.org" }
        case .github, .website:
            model.enterDestination(screen == .github ? "github.com/example/catalog/issues" : "catalog.example")
            model.finishDestination()
            model.draft.message = "The search results disappear when I go back."
        case .checks:
            let address = "beta@maps.example"
            for kind in RuleKind.allCases { choices.setRule(.ask, kind, for: KnownDestination.id(email: address), name: address) }
            model.email = address
            model.draft.message = "See the screenshot. The map stays empty when I sign in with password: sunflower-42 on my phone."
            model.draft.append([samplePhoto()])
        case .failed:
            model.draft.message = "Search loses my filters when I go back to the results."
            model.draft.title = FeedbackTitle(text: "Search filters reset on return")
            model.draft.app = SelectedApp(name: "Sample Catalog", version: "2.1.0")
            model.review()
            model.destination = LocalReceiver.endpoint(port: model.port)
            model.status = "Delivery unconfirmed."
        default: break
        }
        if screen == .new || screen == .pictures || screen == .checks {
            model.suggestion = SelectedApp(name: "Sample Catalog", version: "2.1.0")
            model.capture.showPreview(try! Evidence(image: sampleScreenshot(rows: 2), name: "Sample"))
        }
        return model
    }

    private static func history(_ picture: Evidence) -> [SentFeedback] {
        func sent(_ title: String, _ message: String, ago: TimeInterval, email: String? = nil, address: String? = nil, asks: Bool = false) -> SentFeedback {
            var draft = Draft(title: FeedbackTitle(text: title), message: message, files: asks ? [picture] : [])
            if asks { draft.place(picture, at: nil) }
            var entry = SentFeedback(try! draft.review(), at: Date().addingTimeInterval(-ago), email: email, address: address.flatMap(URL.init))
            if address != nil { entry.report = URL(string: "https://api.github.com/repos/example/catalog/issues/12") }
            else if email == nil { entry.report = URL(string: "http://127.0.0.1:9/reports/\(asks ? 2 : 1)") }
            return entry
        }
        return [sent("Search filters reset on return", "Search loses my filters when I go back to the results.", ago: 7200),
                sent("Checkout button hidden", "The checkout button is under the keyboard on my phone.", ago: 100_000, email: "support@shop.example"),
                sent("Empty search page", "Searching for a single letter shows an empty page.", ago: 200_000, address: "ufb+github://github.com/example/catalog"),
                sent("Results scroll position", "The results list scrolls back to the top.", ago: 400_000, asks: true)]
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

/// What someone added while trying the samples.
private final class SampleReplies: @unchecked Sendable {
    static let shared = SampleReplies()
    private let lock = NSLock()
    private var sent: [String: [(reply: SentReply, date: Date)]] = [:]

    func add(_ reply: SentReply, to path: String) { lock.withLock { sent[path, default: []].append((reply, Date())) } }

    /// The same, as comments on GitHub.
    func comments(for path: String) -> [String] {
        lock.withLock { sent[path] ?? [] }.map { item in
            """
            {"id": 2, "html_url": "https://github.com/example/catalog/issues/12", "created_at": "\(item.date.formatted(.iso8601))", "user": {"login": "sam-example"}, "body": "<!-- ufb:\(item.reply.id) -->"}
            """
        }
    }

    /// More items for a list of messages, or nothing.
    func json(for path: String) -> String {
        lock.withLock { sent[path] ?? [] }.map { item in
            #", {"from": "reporter", "id": "\#(item.reply.id)", "time": "\#(item.date.formatted(.iso8601))"}"#
        }.joined()
    }
}

private struct SampleTaker: Taker {
    /// Asks what the real one would, but opens nothing.
    var real: (any Taker)?
    func questions(about message: EmailMessage) -> [SendQuestion] { real?.questions(about: message) ?? [] }
    func open(_ message: EmailMessage) async throws { try await Task.sleep(for: .milliseconds(600)) }
}

extension GitHubAccount {
    /// Someone made up, who can push to every repository that anyone types.
    static let sample = GitHubAccount(person: "sam-example", connection: .sampleGitHub) { GitHubTool.Account(person: "sam-example", token: "sample") }
}

private extension Connection {
    /// Answers like GitHub, slowly enough to see.
    static let sampleGitHub = Connection { request in
        try await Task.sleep(for: .milliseconds(500))
        let path = request.url?.path ?? "", post = request.httpMethod == "POST"
        func time(ago: TimeInterval) -> String { Date().addingTimeInterval(-ago).formatted(.iso8601) }
        let issue = """
            {"number": 12, "html_url": "https://github.com/example/catalog/issues/12", "state": "open", "created_at": "\(time(ago: 200_000))", "title": "Empty search page"}
            """
        let comment = """
            {"id": 1, "html_url": "https://github.com/example/catalog/issues/12", "created_at": "\(time(ago: 100_000))", "user": {"login": "alex-example"}, "body": "Thanks! I can see it too. Does it also happen with two letters?"}
            """
        let own = SampleReplies.shared.comments(for: path.replacingOccurrences(of: "/comments", with: ""))
        let body = path == "/user-attachments/assets" ? #"{"url": "https://github.com/user-attachments/assets/1"}"#
            : path.hasSuffix("/comments") ? post ? comment : "[\(([comment] + own).joined(separator: ","))]"
            : path.hasSuffix("/issues") && !post ? "[]"
            : path.contains("/issues") ? issue
            : #"{"id": 1, "private": false, "has_issues": true, "permissions": {"push": true}}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: post ? 201 : 200, httpVersion: nil, headerFields: nil)!)
    }

    /// Answers like a receiver, slowly enough to see.
    static let sample = Connection { request in
        try await Task.sleep(for: .milliseconds(700))
        let post = request.httpMethod == "POST"
        func time(ago: TimeInterval) -> String { Date().addingTimeInterval(-ago).formatted(.iso8601) }
        let replies = SampleReplies.shared.json(for: request.url?.path ?? "")
        let body = post ? ##"{"ref": "#13", "report": "/reports/13"}"##
            : request.url?.path == "/reports/2" ? """
                {"report": "/reports/2", "received": "\(time(ago: 400_000))", "ref": "#9", "status": "Looking into it", "needsReply": \(replies.isEmpty), "messages": [
                {"from": "you", "time": "\(time(ago: 399_000))", "text": "It only happens after I open a result."},
                {"from": "team", "time": "\(time(ago: 390_000))", "text": "Which browser do you use?"}\(replies)]}
                """
            : request.url?.path.hasPrefix("/reports") == true ? """
                {"report": "/reports/1", "received": "\(time(ago: 7200))", "ref": "#12", "status": "Fixed in 2.5", "messages": [
                {"from": "team", "time": "\(time(ago: 3000))", "text": "Thanks! Your filters now stay when you go back."}\(replies)]}
                """ : #"{"send": {"url": "/feedback"}}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: post ? 201 : 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// A made-up photo that says it was taken in the middle of the ocean.
func samplePhoto(name: String = "Photo.jpg", rows: Int = 4) -> Evidence {
    let source = CGImageSourceCreateWithData(sampleScreenshot(rows: rows) as CFData, nil)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    let place: [CFString: Any] = [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N",
                                  kCGImagePropertyGPSLongitude: 40.25, kCGImagePropertyGPSLongitudeRef: "W"]
    CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImagePropertyGPSDictionary: place] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return Evidence(info: FileInfo(name: name, mediaType: "image/jpeg", data: data as Data), bytes: data as Data)
}
#endif
