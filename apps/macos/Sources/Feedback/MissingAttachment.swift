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

extension View {
    func attachmentReminder(_ reminder: Binding<MissingAttachment?>, sendAnyway: @escaping () -> Void) -> some View {
        let presented = Binding(get: { reminder.wrappedValue != nil },
                                set: { if !$0 { reminder.wrappedValue = nil } })
        return alert("Missing attachment?", isPresented: presented, presenting: reminder.wrappedValue) { _ in
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Send Anyway", action: sendAnyway)
        } message: { missing in
            Text(missing.rawValue)
        }
    }
}
