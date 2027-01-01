import AppIntents

struct FeedbackShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ComposeFeedbackIntent(), phrases: [
            "Compose feedback in \(.applicationName)",
            "Start a report in \(.applicationName)"
        ], shortTitle: "Compose Feedback", systemImageName: "square.and.pencil")
    }
}
