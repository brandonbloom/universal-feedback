import AppIntents
import SwiftUI
import UFBApp

@main struct FeedbackApp: App {
    var body: some Scene { FeedbackScene() }
}

// Shortcuts only finds these in the app itself.
struct AppPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [FeedbackIntents.self] }
}

struct FeedbackShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ComposeFeedbackIntent(), phrases: [
            "Compose feedback in \(.applicationName)",
            "Start a report in \(.applicationName)"
        ], shortTitle: "Compose Feedback", systemImageName: "square.and.pencil")
    }
}
