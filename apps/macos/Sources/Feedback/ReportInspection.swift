import SwiftUI
@_spi(Apps) import UFB

/// One message in a report’s thread. It takes the full width, as in an email thread.
struct ThreadMessage<Content: View>: View {
    let author: String
    /// It waits for the person.
    var asks = false
    let date: Date?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: author).fontWeight(.semibold).foregroundStyle(asks ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                Spacer()
                if let date {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.secondary)
                }
            }.padding(.top, 4)
            content
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sent report and what the receiver says about it.
struct ReportStatus<Original: View, Added: View>: View {
    let address: URL
    var connection = Connection.direct
    let github: GitHubAccount
    /// Changes when there is something new to load.
    var refresh = 0
    let didLoad: (TrackedReport) -> Void
    /// The report as it was sent. It is the first message.
    @ViewBuilder let original: Original
    /// What the person added since, in this app’s own words.
    let added: (TrackedReport.Message) -> Added?
    @State private var report: TrackedReport?
    @State private var attempt = 0
    @State private var failure: String?

    private var isIssue: Bool { GitHubIssues.owns(address) }

    // The receiver chose this address. It has to stay there. The one for an issue is checked already.
    private var page: URL? {
        report?.page.flatMap(URL.init(string:)).flatMap { isIssue || LocalReceiver.owns($0, at: address) ? $0 : nil }
    }

    private func author(_ message: TrackedReport.Message, asks: Bool) -> String {
        message.isFromTeam ? message.author ?? (asks ? "Question" : "Reply") : "You"
    }

    /// Receivers write times for software.
    private func date(_ time: String?) -> Date? {
        guard let time else { return nil }
        return (try? Date.ISO8601FormatStyle().parse(time)) ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(time))
    }

    /// The team’s last message is a question until someone answers it.
    private func asks(_ report: TrackedReport, at index: Int) -> Bool {
        report.needsReply == true && index == (report.messages?.count ?? 0) - 1
    }

    var body: some View {
        if let report, report.status != nil || report.ref != nil {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let status = report.status {
                    Text(verbatim: status).fontWeight(.semibold)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(report.needsReply == true ? AnyShapeStyle(.orange.opacity(0.18)) : AnyShapeStyle(.tint.opacity(0.14)), in: Capsule())
                        .accessibilityLabel("Status: \(status)")
                }
                if let ref = report.ref { Text(verbatim: ref).foregroundStyle(.secondary) }
            }.font(.callout)
        }
        original
        Group {
            if let report {
                if let missing = report.missing, !missing.isEmpty {
                    Text(verbatim: "Files that haven’t arrived: \(missing.formatted())")
                }
                ForEach(Array((report.messages ?? []).enumerated()), id: \.offset) { index, message in
                    let question = message.isFromTeam && asks(report, at: index)
                    ThreadMessage(author: author(message, asks: question), asks: question, date: date(message.time)) {
                        if let own = added(message) { own } else { Text(verbatim: message.text ?? "").font(.title3) }
                    }
                }
                if let page { Link(isIssue ? "Open Issue in Browser" : "Open Report in Browser", destination: page) }
            } else if let failure {
                Text(failure)
                Button("Try Again") { attempt += 1 }
            } else {
                ProgressView("Loading report…").controlSize(.small)
            }
        }
        .task(id: [attempt, refresh]) {
            failure = nil
            do {
                let result = try await github.report(address, using: connection)
                guard !Task.isCancelled else { return }
                report = result
                didLoad(result)
            } catch let refusal as RefusedReport where [404, 410].contains(refusal.status) {
                failure = isIssue ? "GitHub no longer has this issue, or your account can’t see it." : "The receiver no longer has this report."
            } catch let problem as Problem {
                failure = problem.localizedDescription
            } catch {
                if !Task.isCancelled { failure = (error as? Tracker.Refusal)?.localizedDescription
                    ?? (isIssue ? "Couldn’t reach GitHub."
                        : LocalReceiver.isLocal(address) ? "Couldn’t load this report. Check the local receiver." : "Couldn’t load this report.") }
            }
        }
    }
}
