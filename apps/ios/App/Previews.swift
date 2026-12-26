#if DEBUG
import SwiftUI
import UFB
@_spi(Apps) import UFBUI

@MainActor
private func editorPreview(delivered: Bool) -> some View {
    var report = Report(
        id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
        producer: ReportingApp(name: "Feedback", version: "0.1.0"),
        subject: FeedbackTitle(text: "Search filters reset on return"),
        message: "I select a filter and open a result. When I go back, the list shows every result again.",
        destination: "https://feedback.example")
    if !delivered {
        report.message = "I filtered the list and opened a result."
        try! report.attach(sampleScreenshot(), name: "Results.png", type: "image/png")
        report.place(report.files[0], at: nil)
        report.setText("Then I went back, and every result was there again.", after: report.files[0].id)
        report.subject = FeedbackTitle(text: "Search filters reset on return")
    }
    if delivered {
        report.frozen = try! report.sentCopy()
        report.receipt = Receipt(received: "2026-12-20T12:00:00Z")
        report.delivered = true
    }
    let library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    return Editor(report: report, library: library, session: HouseholdSession())
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
}

#Preview("Email") {
    var report = Report(
        id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
        producer: ReportingApp(name: "Feedback", version: "0.1.0"),
        subject: FeedbackTitle(text: "Search filters reset on return"),
        message: "I filtered the list and opened a result.",
        destination: "sam@example.org")
    try! report.attach(sampleScreenshot(), name: "Results.png", type: "image/png")
    report.place(report.files[0], at: nil)
    report.setText("Then I went back, and every result was there again.", after: report.files[0].id)
    report.subject = FeedbackTitle(text: "Search filters reset on return")
    let library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    return Editor(report: report, library: library, session: HouseholdSession())
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
}
#Preview("GitHub destination") {
    let report = Report(message: "When I go back, the search filters reset.",
                        destination: "ufb+github://github.com/example/board")
    let library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    return Editor(report: report, library: library, session: HouseholdSession())
}
#Preview("Security problem") {
    var report = Report(
        id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
        producer: ReportingApp(name: "Feedback", version: "0.1.0"),
        message: "Anyone with a link to my list can also delete it.",
        destination: "security@example.org")
    report.security = true
    let library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    return Editor(report: report, library: library, session: HouseholdSession())
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
}
/// A sent report with a question that nobody has answered yet.
@MainActor
private func conversationPreview() -> some View {
    var report = Report(
        id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
        producer: ReportingApp(name: "Feedback", version: "0.1.0"),
        subject: FeedbackTitle(text: "Search filters reset on return"),
        message: "I select a filter and open a result. When I go back, the list shows every result again.",
        destination: "https://feedback.example")
    report.frozen = try! report.sentCopy()
    report.receipt = Receipt(received: "2026-12-20T12:00:00Z")
    report.delivered = true
    let tracked = try! JSONDecoder().decode(TrackedReport.self, from: Data("""
        {"report": "https://feedback.example/reports/1", "received": "2026-12-20T12:00:00Z", "ref": "#12",
         "status": "Needs information", "needsReply": true, "messages": [
           {"id": "1", "from": "team", "time": "2026-12-20T13:30:00Z", "text": "Thanks. We can see it too."},
           {"id": "2", "from": "reporter", "time": "2026-12-20T13:53:00Z",
            "text": "It happens every time with two filters, and about half the time with one."},
           {"id": "3", "from": "team", "time": "2026-12-21T09:20:00Z", "text": "Which filters did you choose?"}]}
        """.utf8))
    let library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    return Editor(report: report, library: library, session: HouseholdSession(),
                  conversation: try! Conversation(report, in: library, tracked: tracked))
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
}

/// A draft for a website that asks who is writing.
@MainActor
private func askingPreview(from: String? = nil, person: String? = nil, required: Bool = false) -> some View {
    var report = Report(
        id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
        producer: ReportingApp(name: "Feedback", version: "0.1.0"),
        message: "When I go back, the search filters reset.",
        destination: "https://feedback.example")
    report.from = from
    var site = Site(send: .init(url: URL(string: "https://feedback.example/feedback")!))
    site.identity = Identity(required: required, why: "Hear back when it’s fixed.",
                             resource: URL(string: "https://feedback.example/")!)
    let signIns = SignIns(vault: sampleVault(person.map { [("https://feedback.example/", $0)] } ?? []))
    let library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    return Editor(report: report, library: library, session: HouseholdSession(), signIns: signIns,
                  found: ("https://feedback.example", site))
        .environment(\.locale, Locale(identifier: "en_US"))
}
func sampleVault(_ people: [(String, String)]) -> SignInVault {
    let all = people.map { resource, person in
        try! JSONDecoder().decode(SignIn.self, from: JSONSerialization.data(withJSONObject: [
            "id": UUID().uuidString, "resource": resource, "clientID": "sample", "person": person,
            "tokenAddress": "https://login.example/token", "token": ["access": "sample", "expires": 4e9],
        ]))
    }
    return SignInVault(load: { all }, save: { _ in }, delete: { _ in })
}
#Preview("From asked") { askingPreview() }
#Preview("From required") { askingPreview(required: true) }
#Preview("From account") { askingPreview(person: "sam@example.org") }
#Preview("From anonymous") { askingPreview(from: Sender.anonymous) }
@MainActor private let previewAccounts = SignIns(vault: sampleVault([
    ("https://feedback.example/", "sam@example.org"), ("https://board.example/", "Sam Rivera"),
]))
private let previewZone = TimeZone(secondsFromGMT: 0)!
#Preview("Accounts") { NavigationStack { AccountList(signIns: previewAccounts) {} } }
#Preview("Settings") { SettingsSheet(choices: .sample, signIns: previewAccounts) {} }
#Preview("Settings destinations") {
    NavigationStack { DestinationList(choices: .sample) }.environment(\.timeZone, previewZone)
}
#Preview("Settings destination") {
    NavigationStack { DestinationPage(choices: .sample, id: "https://maps.example#public") }.environment(\.timeZone, previewZone)
}
#Preview("Settings rule") {
    NavigationStack {
        RuleSettings(choices: .sample, kind: .location).navigationTitle(RuleKind.location.name).navigationBarTitleDisplayMode(.inline)
    }
}
private let publicSite: Site = {
    var site = Site(send: .init(url: URL(string: "https://board.example/feedback")!))
    site.visibility = .public
    return site
}()
#Preview("Marks in a draft") {
    Editor(report: Samples.marks, library: Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString)),
           session: HouseholdSession(), choices: Choices(), found: ("https://board.example", publicSite))
        .environment(\.locale, Locale(identifier: "en_US"))
}
#Preview("Questions at Send") {
    SendCheckSheet(place: SendPlace(name: "board.example", origin: URL(string: "https://board.example")!, site: publicSite),
                   questions: [.site(.public, to: nil), .secret("plum-42-sky"), .locations(["Photo.jpeg"])], security: {}) { _ in }
}
#Preview("Draft") { editorPreview(delivered: false) }
#Preview("Sent feedback") { editorPreview(delivered: true) }
#Preview("Conversation") { conversationPreview() }
#endif
