import SwiftUI
import UFB
import UFBUI

@main
struct LittleListApp: App {
    @State private var showingFeedback = false

    // `ufb-server sink` on this Mac, which the simulator can reach.
    private let receiver = Site.Destination(url: URL(string: "http://127.0.0.1:8788/feedback")!)

    var body: some Scene {
        WindowGroup {
            TaskList(showingFeedback: $showingFeedback)
                .feedbackForm(isPresented: $showingFeedback, fields: ["app": "Little List", "version": "1.0", "os": Self.system]) { report in
                    try await Connection.direct.send(report, to: receiver)
                }
        }
    }

    private static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(iOS)
        return "iOS \(version.majorVersion).\(version.minorVersion)"
        #else
        return "macOS \(version.majorVersion).\(version.minorVersion)"
        #endif
    }
}

private struct TaskList: View {
    @Binding var showingFeedback: Bool
    @State private var done: Set<String> = ["Water the plants"]
    private let tasks = ["Water the plants", "Pick a film for Friday", "Call the plumber", "Return library books"]

    var body: some View {
        NavigationStack {
            List(tasks, id: \.self) { task in
                Button {
                    done.formSymmetricDifference([task])
                } label: {
                    Label(task, systemImage: done.contains(task) ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("Little List")
            .toolbar { Button("Feedback", systemImage: "bubble.left") { showingFeedback = true } }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 420)
        #endif
    }
}
