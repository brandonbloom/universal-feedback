import SwiftUI

enum MissingAttachment: String {
    case screenshot = "You mention a screenshot, but no image is attached."
    case video = "You mention a video or screen recording, but no video is attached."
    case both = "You mention a screenshot and a video, but neither is attached."
    case file = "You mention an attachment, but no files are attached."

    static func check(message: String, mediaTypes: [String]) -> Self? {
        func mentions(_ pattern: String) -> Bool {
            message.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        let image = !mediaTypes.contains { $0.hasPrefix("image/") } && mentions(#"\bscreen\s?shots?\b"#)
        // A report about video playback alone does not imply a missing recording.
        let video = !mediaTypes.contains { $0.hasPrefix("video/") } && (
            mentions(#"\bscreen\s?recordings?\b"#) ||
            mentions(#"\b(see|attached|included)\s+((the|a|this|my|attached|included)\s+)?videos?\b"#) ||
            mentions(#"\bvideos?\s+(attached|included)\b"#)
        )
        if image && video { return .both }
        if image { return .screenshot }
        if video { return .video }
        if mediaTypes.isEmpty && mentions(#"\b(attached|attachments?)\b"#) { return .file }
        return nil
    }
}

struct SendChecks: Equatable {
    let missing: MissingAttachment?
    let pendingScreenshot: Bool

    init?(message: String, mediaTypes: [String], pendingScreenshot: Bool = false) {
        missing = MissingAttachment.check(message: message, mediaTypes: mediaTypes)
        self.pendingScreenshot = pendingScreenshot
        guard missing != nil || pendingScreenshot else { return nil }
    }

    var message: String {
        var messages = [String]()
        if let missing { messages.append(missing.rawValue) }
        if pendingScreenshot {
            messages.append("The suggested screenshot will be left out. To attach it, cancel and choose Include.")
        }
        return messages.joined(separator: "\n\n")
    }
}

extension View {
    func sendChecksAlert(_ checks: Binding<SendChecks?>, sendAnyway: @escaping () -> Void) -> some View {
        let presented = Binding(get: { checks.wrappedValue != nil },
                                set: { if !$0 { checks.wrappedValue = nil } })
        return alert("Send checks", isPresented: presented, presenting: checks.wrappedValue) { _ in
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Send Anyway", action: sendAnyway)
        } message: { result in
            Text(result.message)
        }
    }
}
