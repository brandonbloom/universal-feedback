#if DEBUG
import SwiftUI
import UFB

@MainActor
private func composerPreview(failed: Bool = false) -> some View {
    let model = Composer()
    model.configureReceiver(port: "57704", approval: Approval(arguments: [
        "UFBPort": "57704", "UFBApprovalDirectory": "/example/approved"
    ]))
    model.draft.message = "Search loses my filters when I go back to the results."
    model.draft.title = FeedbackTitle(text: "Search filters reset on return", generated: true)
    model.suggestion = "Sample Catalog · com.example.catalog · 2.1.0"
    if !failed {
        let image = NSImage(size: NSSize(width: 160, height: 90), flipped: false) { rect in
            NSColor.systemIndigo.setFill()
            rect.fill()
            NSColor.white.setFill()
            for width: CGFloat in [110, 75, 96] {
                NSRect(x: 12, y: width - 55, width: width, height: 6).fill()
            }
            return true
        }
        model.capture.showPreview(try! Evidence(image: image.tiffRepresentation!, name: "Sample"))
    }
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
