#if DEBUG
import SwiftUI
import UFB

@MainActor
private func composerPreview(failed: Bool = false) -> some View {
    let model = Composer()
    model.configureReceiver(port: "57704", approval: Approval(arguments: [
        "UFBPort": "57704", "UFBApprovalDirectory": "/example/approved"
    ]))
    model.draft.message = failed ? "Search loses my filters when I go back to the results."
        : "I filtered the list and opened a result."
    model.draft.title = FeedbackTitle(text: "Search filters reset on return", generated: true)
    model.suggestion = "Sample Catalog · com.example.catalog · 2.1.0"
    if !failed {
        try! model.draft.addImage(sampleScreenshot(rows: 2))
        model.draft.place(model.draft.files[0], at: nil)
        model.draft.setText("Then I went back, and every result was there again.", after: model.draft.files[0].id)
        model.draft.title = FeedbackTitle(text: "Search filters reset on return", generated: true)
        model.capture.showPreview(try! Evidence(image: sampleScreenshot(rows: 2), name: "Sample"))
    }
    model.cursor.focus = nil
    if failed {
        model.includesAppDetails = true
        let manifest = try! Manifest(
            id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
            message: model.draft.message, subject: model.draft.title?.value, subjectSource: "generated", app: model.draft.app,
            reportingApp: model.draft.producer?.name, reportingAppVersion: model.draft.producer?.version)
        model.report = Report(manifest: manifest, files: [])
        model.destination = LocalTransport.endpoint(port: model.port)
        model.status = "Delivery unconfirmed. Check the receiver and retry."
    }
    return Editor(model: model, dismiss: {}).frame(width: 560, height: 590)
}

#Preview("Email") {
    let model = Composer()
    model.draft.message = "I filtered the list and opened a result."
    model.draft.title = FeedbackTitle(text: "Search filters reset on return")
    try! model.draft.addImage(sampleScreenshot(rows: 2))
    model.draft.place(model.draft.files[0], at: nil)
    model.draft.setText("Then I went back, and every result was there again.", after: model.draft.files[0].id)
    model.cursor.focus = nil
    model.email = "sam@example.org"
    model.emailed = EmailHandoff()
    return Editor(model: model, dismiss: {}).frame(width: 560, height: 590)
}
#Preview("Draft") { composerPreview() }
#Preview("Retry") { composerPreview(failed: true) }

#Preview("Sent feedback") {
    let file = Artifact(name: "results.png", mediaType: "image/png", data: Data([1]))
    let manifest = try! Manifest(id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
                                 message: "The results list scrolls back to the top.", subject: "Results scroll position", artifacts: [file])
    let history = HistorySelection()
    history.entries = [SentFeedback(manifest, at: Date(timeIntervalSince1970: 1700000000))]
    return HistoryView(history: history, composer: Composer(), openDraft: {})
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .frame(width: 760, height: 460)
}

#Preview("Recent feedback") {
    let history = HistorySelection()
    let newest = try! Manifest(id: UUID(uuidString: "5ae975d1-9e07-4f9d-8b8f-76d58307443a")!,
                               message: "Search loses my filters when I go back to the results.",
                               subject: "Search filters reset on return")
    let prior = try! Manifest(id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
                              message: "The results list scrolls back to the top.", subject: "Results scroll position")
    history.entries = [
        SentFeedback(newest, at: Date(timeIntervalSince1970: 1700000000)),
        SentFeedback(prior, at: Date(timeIntervalSince1970: 1699900000))
    ]
    let composer = Composer()
    composer.draft.message = "Search results appear twice"
    composer.draftEntries = [
        DraftEntry(id: composer.localID, title: composer.draft.message,
                   modified: Date(timeIntervalSince1970: 1700100000), retry: false, fileCount: 0),
        DraftEntry(id: UUID(), title: "Collection page won’t load",
                   modified: Date(timeIntervalSince1970: 1700050000), retry: true, fileCount: 1)
    ]
    return HistoryView(history: history, composer: composer, openDraft: {})
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .frame(width: 760, height: 460)
}
#endif
