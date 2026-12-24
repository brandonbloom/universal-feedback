import SwiftUI
import UIKit
let scenario = CommandLine.arguments.dropFirst().first ?? "plain"
let logURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("log")
func note(_ text: String) {
    let old = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
    try? (old + text + "\n").write(to: logURL, atomically: true, encoding: .utf8)
}
@main struct Main: App { var body: some Scene { WindowGroup { Root() } } }
struct Root: View {
    @State var text = ""; @State var feedback = false; @State var other = false; @FocusState var focused: Bool
    var body: some View {
        VStack { Text("Shake"); TextField("Note", text: $text).focused($focused) }
            .shakeToFeedback(isEnabled: scenario != "off") { note("OPEN (already \(feedback))"); feedback = true }
            .sheet(isPresented: $feedback) { Text("Feedback") }
            .sheet(isPresented: $other) { Text("Other") }
            .task {
                note("start")
                if ["empty", "typing", "typed-then-done"].contains(scenario) { focused = true }
                if scenario == "sheet" { other = true }
                try? await Task.sleep(for: .seconds(2))
                if scenario.hasPrefix("typ") { UIApplication.shared.sendAction(#selector(UIResponder.typeHello), to: nil, from: nil, for: nil) }
                try? await Task.sleep(for: .seconds(1))
                if scenario == "typed-then-done" { focused = false }
                try? await Task.sleep(for: .seconds(1))
                note("text \(text) focused \(focused)")
            }
    }
}
extension UIResponder {
    @objc func typeHello() { (self as? UITextInput)?.insertText("Hello"); note("undo \(String(describing: undoManager?.canUndo))") }
}
