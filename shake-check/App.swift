import UIKit
import WebKit
let scenario = CommandLine.arguments.dropFirst().first ?? "focused"
let logURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("log")
@MainActor func note(_ text: String) {
    let old = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
    try? (old + text + "\n").write(to: logURL, atomically: true, encoding: .utf8)
}
@MainActor func responder(_ v: UIView) -> UIView? {
    if v.isFirstResponder { return v }
    for s in v.subviews { if let f = responder(s) { return f } }
    return nil
}
@main class Delegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds); window!.rootViewController = Page(); window!.makeKeyAndVisible(); return true
    }
}
class Page: UIViewController {
    let web = WKWebView()
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        web.frame = view.bounds; view.addSubview(web)
        web.loadHTMLString("<meta name=viewport content='width=device-width'><input id=t style='font-size:20px'><button id=b>Go</button>", baseURL: URL(string: "https://example.org"))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            @MainActor func js(_ s: String) async -> String { String(describing: (try? await web.evaluateJavaScript(s)) ?? "nil") }
            web.becomeFirstResponder()
            if scenario != "untouched" {
                _ = await js("t.focus();1")
                try? await Task.sleep(for: .seconds(1))
                let first = responder(view)
                note("responder \(first.map { String(describing: type(of: $0)) } ?? "none")")
                (first as? UITextInput)?.insertText("Hello")
                try? await Task.sleep(for: .seconds(1))
            }
            if scenario == "blurred" || scenario == "blurred-tap" { _ = await js("t.blur();1") }
            if scenario == "blurred-tap" { web.endEditing(true) }
            if scenario == "button" { _ = await js("b.focus();1") }
            try? await Task.sleep(for: .seconds(1))
            let now = responder(view)
            note("text \(await js("t.value")) active \(await js("document.activeElement.tagName")) responder \(now.map { String(describing: type(of: $0)) } ?? "none") canUndo \(String(describing: (now ?? view.window!).undoManager?.canUndo))")
            while true {
                try? await Task.sleep(for: .milliseconds(500))
                let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
                for w in windows { if let p = w.rootViewController?.presentedViewController { note("ALERT \(type(of: p)) \(p.title ?? "")"); return } }
            }
        }
    }
}
