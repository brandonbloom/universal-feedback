import AppIntents
import Foundation

/// Public, because each app names its own shortcuts for it.
public struct ComposeFeedbackIntent: AppIntent {
    public static var title: LocalizedStringResource = "Compose Feedback"
    public static var description = IntentDescription("Open a new draft to review and send in the app.")
    public static var openAppWhenRun: Bool { true }
    public static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Message")
    public var message: String?

    public init() {}

    public static var parameterSummary: some ParameterSummary {
        Summary("Compose feedback") { \.$message }
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        let text = message ?? ""
        guard text.unicodeScalars.count <= 16_384 else { throw DraftIntentError.tooLong }
        #if os(macOS)
        guard let agent = MenuAgent.running else { throw DraftIntentError.unavailable }
        try await agent.composeFromShortcut(text)
        #else
        try FeedbackPresentation.shared.compose(text)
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
