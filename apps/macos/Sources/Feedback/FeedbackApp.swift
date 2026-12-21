import SwiftUI
import Carbon.HIToolbox

@main
struct FeedbackApp: App {
    @NSApplicationDelegateAdaptor(MenuAgent.self) var agent
    var body: some Scene { Settings { EmptyView() } }
}

@MainActor
final class MenuAgent: NSObject, NSApplicationDelegate {
    private let model = Composer()
    private var item: NSStatusItem!
    private var shortcut: EventHotKeyRef?
    private lazy var window: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: Editor(model: model)))
        window.title = "Universal Feedback"
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 560, height: 590))
        window.center()
        return window
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "bubble.left.and.text.bubble.right",
                                     accessibilityDescription: "Universal Feedback")
        let menu = NSMenu()
        let capture = menu.addItem(withTitle: "Compose Feedback…", action: #selector(show), keyEquivalent: "")
        capture.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Universal Feedback", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu

        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let agent = Unmanaged<MenuAgent>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in agent.show() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), nil)
        if installed == noErr,
           RegisterEventHotKey(UInt32(kVK_ANSI_F), UInt32(cmdKey | optionKey | shiftKey),
                               EventHotKeyID(signature: 0x55464231, id: 1),
                               GetApplicationEventTarget(), 0, &shortcut) == noErr {
            capture.title += "    ⌥⇧⌘F"
        }

        // A local demo can open a blank draft without sampling the foreground app.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if let port = arguments["UFBPort"] as? String, LocalTransport.endpoint(port: port) != nil {
            model.approval = Approval(arguments: arguments)
            model.port = port
            presentComposer()
        }
    }

    @objc func show() {
        if model.report == nil, model.draft.app == nil,
           let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let version = app.bundleURL.flatMap { Bundle(url: $0) }?
                .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            model.suggestion = [app.localizedName, app.bundleIdentifier, version]
                .compactMap { $0 }.joined(separator: " · ")
        }
        presentComposer()
    }

    private func presentComposer() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
