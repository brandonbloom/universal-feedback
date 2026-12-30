import Foundation
@_spi(Apps) import UFB
@_spi(Apps) import UFBUI

/// A sent report to add to, and what the team asked about it, if anything.
struct Question: Equatable, Identifiable {
    let report: UUID
    /// Where the report lives. An answer goes there too.
    let address: URL
    let title: String
    let text: String
    var id: UUID { report }
}

/// What the team wrote about a sent report that the person hasn’t dealt with.
struct WaitingReply: Equatable, Identifiable {
    let report: UUID
    let title: String
    let text: String
    /// Set while the team needs an answer.
    let question: Question?
    var id: UUID { report }

    init?(_ tracked: TrackedReport, about entry: SentFeedback) {
        guard let address = entry.report else { return nil }
        let messages = tracked.messages ?? []
        let replies = messages.filter(\.isFromTeam)
        let text = replies.last?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Someone who just answered is waiting for the team, whatever the tracker says.
        let asks = tracked.needsReply == true && messages.last?.isFromTeam ?? true
        guard asks || replies.count > entry.repliesRead ?? replies.count else { return nil }
        report = entry.id
        title = entry.title
        self.text = text.isEmpty ? asks ? "The team needs more from you." : "New reply" : text
        question = asks ? Question(report: entry.id, address: address, title: entry.title, text: self.text) : nil
    }
}

extension RecentFeedback {
    /// Ask about recent reports. A place that doesn’t answer changes nothing.
    /// This runs every minute. A tracker elsewhere and GitHub serve everyone, so those wait longer.
    func checkReplies(using connection: Connection? = nil, now: Date = Date()) async {
        let tracker = replying?.composer.tracker
        let connection = connection ?? tracker?.connection ?? .direct
        let asksElsewhere = now.timeIntervalSince(checkedElsewhere) > 600
        if asksElsewhere { checkedElsewhere = now }
        for entry in entries {
            guard let address = entry.report,
                  LocalReceiver.isLocal(address) || asksElsewhere && (tracker?.owns(address) == true || GitHubIssues.owns(address)),
                  let tracked = try? await github.report(address, using: connection) else { continue }
            noteReplies(tracked, to: entry.id)
        }
    }
}

extension LocalReceiver {
    static func isLocal(_ url: URL) -> Bool {
        url.port.flatMap { endpoint(port: String($0)) }.map { owns(url, at: $0) } == true
    }
}
