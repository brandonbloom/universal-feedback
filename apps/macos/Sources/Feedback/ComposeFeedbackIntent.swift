import AppIntents
import Foundation

struct ComposeFeedbackIntent: AppIntent {
    static var title: LocalizedStringResource = "Compose Feedback"
    static var description = IntentDescription("Open a new draft to review and send in the app.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Message")
    var message: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Compose feedback") { \.$message }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let text = message ?? ""
        guard text.unicodeScalars.count <= 16_384 else { throw DraftIntentError.tooLong }
        #if os(macOS)
        guard let agent = MenuAgent.running else { throw DraftIntentError.unavailable }
        try await agent.composeFromShortcut(text)
        #else
        try FeedbackPresentation.shared.compose(text, useHousehold: UserDefaults.standard.bool(forKey: "householdDestination"))
        #endif
        return .result()
    }
}

enum DraftIntentError: LocalizedError {
    case tooLong, unavailable

    var errorDescription: String? {
        switch self {
        case .tooLong: return "Shorten the message to 16,384 characters or fewer."
        case .unavailable: return "Finish the open feedback task and try again."
        }
    }
}

struct FeedbackShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ComposeFeedbackIntent(), phrases: [
            "Compose feedback in \(.applicationName)",
            "Start a report in \(.applicationName)"
        ], shortTitle: "Compose Feedback", systemImageName: "square.and.pencil")
    }
}
