import SwiftUI
import UFB
import UFBTV

@main
struct LittleListApp: App {
    @State private var showingFeedback = false

    // `ufb-server sink` on this Mac, which the simulator can reach.
    private let receiver = Site.Destination(url: URL(string: "http://127.0.0.1:8788/feedback")!)

    var body: some Scene {
        WindowGroup {
            TaskList(showingFeedback: $showingFeedback)
                .tvFeedback(isPresented: $showingFeedback, fields: [
                    "app": "Little List", "version": "1.0", "os": "tvOS \(UIDevice.current.systemVersion)",
                ]) { report in
                    try await Connection.direct.send(report, to: receiver)
                }
        }
    }
}

private struct TaskList: View {
    @Binding var showingFeedback: Bool
    @State private var done: Set<String> = []
    private let tasks = ["Water the plants", "Pick a film for Friday", "Call the plumber", "Return library books"]

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            HStack {
                Text("Little List").font(.title)
                Spacer()
                Button("Feedback") { showingFeedback = true }
            }
            .focusSection()
            List(tasks, id: \.self) { task in
                Button {
                    done.formSymmetricDifference([task])
                } label: {
                    Label(task, systemImage: done.contains(task) ? "checkmark.circle.fill" : "circle")
                }
            }
            .focusSection()
        }
    }
}
