import SwiftUI
import UFB

/// Where a sent report can be followed, with the connection that shows it to its sender.
struct FollowUp {
    let address: URL
    let connection: Connection
}

/// What happened to a report after it was sent, and what the person adds to it.
@MainActor @Observable final class Conversation {
    enum Failure: Equatable { case signIn, otherAccount, gone, unavailable }

    struct Message: Identifiable {
        let id: String
        let isFromTeam: Bool
        /// The team is waiting for an answer to this.
        var asks = false
        let date: Date?
        let text: String
        /// This device’s own copy, with its pictures and files.
        var copy: Report?
    }

    /// Everything the person added from this device. It goes away with the report.
    let store: Library
    /// The next message. It is a draft until someone sends it.
    var reply: Report
    private(set) var tracked: TrackedReport?
    private(set) var failure: Failure?
    private var sent: [Report] = []
    /// Sent since the receiver last answered, so its list doesn’t have them yet.
    private var unlisted = Set<UUID>()
    private let original: Report

    init(_ report: Report, in library: Library, tracked: TrackedReport? = nil) throws {
        original = report
        self.tracked = tracked
        store = library.replies(to: report.id)
        reply = Self.blank(for: report)
        try store.reload()
        for entry in store.entries.reversed() {
            let copy = try store.load(entry.id)
            if copy.delivered { sent.append(copy) } else { reply = copy }
        }
    }

    private static func blank(for report: Report) -> Report {
        var reply = Report(destination: report.destination)
        reply.from = report.from
        return reply
    }

    /// The receiver takes replies to this report, or the person already has one here.
    var takesReply: Bool { tracked != nil || reply.frozen != nil || !reply.isBlank }

    var messages: [Message] {
        let copies = Dictionary(sent.compactMap { copy in copy.frozen.map { ($0.id, copy) } }, uniquingKeysWith: { $1 })
        let listed = tracked?.messages ?? []
        let own = sent.filter { copy in tracked == nil || copy.frozen.map { unlisted.contains($0.id) } == true }
        var messages = listed.enumerated().map { index, message in
            Message(id: message.id ?? "\(index)", isFromTeam: message.isFromTeam, date: message.time.flatMap(Date.init(receiver:)),
                    text: message.text ?? "", copy: message.isFromTeam ? nil : message.id.flatMap(UUID.init).flatMap { copies[$0] })
        }
        messages += own.map { Message(id: $0.id.uuidString, isFromTeam: false, date: $0.modified, text: "", copy: $0) }
        if tracked?.needsReply == true, let last = messages.last, last.isFromTeam { messages[messages.count - 1].asks = true }
        return messages
    }

    func load(from place: () async throws -> FollowUp) async {
        failure = nil
        do {
            let place = try await place()
            let before = unlisted
            let answer = try await place.connection.report(place.address)
            guard !Task.isCancelled else { return }
            tracked = answer
            unlisted.subtract(before)
        } catch {
            guard !Task.isCancelled else { return }
            failure = Self.failure(error)
        }
    }

    static func failure(_ error: Error) -> Failure {
        switch error {
        case Issue.account: .otherAccount
        case Issue.signedOut, SignInError.ended: .signIn
        case let refusal as RefusedReport where [404, 410].contains(refusal.status): .gone
        case let refusal as RefusedReport where Household.isLoginStatus(refusal.status): .signIn
        default: .unavailable
        }
    }

    /// Keep the reply as it goes out. Once it arrives, the next one starts empty.
    func record(_ update: Report) throws {
        try store.save(update)
        guard update.delivered, let id = update.frozen?.id else { return reply = update }
        sent.removeAll { $0.id == update.id }
        sent.append(update)
        unlisted.insert(id)
        reply = Self.blank(for: original)
    }

    /// The first copy may have arrived, so a changed one is another message.
    func editAsNew() throws {
        let copy = Report(message: reply.message, destination: reply.destination, files: reply.files,
                          comments: reply.comments, from: reply.from)
        try store.save(copy)
        try store.delete(reply.id)
        reply = copy
    }
}

/// One message in a conversation, like one in an email thread.
struct ThreadMessage<Content: View>: View {
    enum Author { case person, team, question }
    let author: Author
    let date: Date?
    var unconfirmed = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Group {
                    switch author {
                    case .person: Text("You")
                    case .team: Text("Reply")
                    case .question: Text("Question").foregroundStyle(.orange)
                    }
                }
                .fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if unconfirmed {
                    Text("Unconfirmed").fontWeight(.medium).foregroundStyle(.orange)
                } else if let date {
                    Text(date, format: date.threadFormat).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DraftSpace.margin).padding(.vertical, 14)
    }
}

extension Date {
    /// Read a receiver’s time, with or without fractions of a second.
    init?(receiver text: String) {
        guard let date = (try? Date(text, strategy: .iso8601))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) else { return nil }
        self = date
    }

    /// The day and time, with the year only if it isn’t this one.
    var threadFormat: FormatStyle {
        let day = FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        return Calendar.current.isDate(self, equalTo: Date(), toGranularity: .year) ? day : day.year()
    }
}

/// Knows whether the clipboard has a picture. Looking doesn’t read it.
struct ClipboardWatch: ViewModifier {
    @Binding var hasImages: Bool
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onAppear { hasImages = UIPasteboard.general.hasImages }
            .onChange(of: phase) { hasImages = UIPasteboard.general.hasImages }
            .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
                hasImages = UIPasteboard.general.hasImages
            }
    }
}
