#if DEBUG
import SwiftUI
import UFB

@MainActor
private func composerPreview(review: Bool = false, failed: Bool = false) -> some View {
    let model = Composer()
    model.port = "57704"
    model.draft.message = "Search loses my filters when I go back to the results."
    model.draft.app = "Sample Catalog"
    if review {
        let manifest = try! Manifest(
            id: UUID(uuidString: "82d1c1e9-217a-431e-980f-f1e16f534135")!,
            message: model.draft.message, app: model.draft.app)
        model.report = Report(manifest: manifest, files: [])
    }
    if failed {
        model.destination = LocalTransport.endpoint(port: model.port)
        model.status = "Delivery unconfirmed. Check the receiver and retry."
    }
    return Editor(model: model, dismiss: {}).frame(width: 560, height: 590)
}

#Preview("Draft") { composerPreview() }
#Preview("Review") { composerPreview(review: true) }
#Preview("Retry") { composerPreview(review: true, failed: true) }

#Preview("Sent feedback") {
    let file = Artifact(name: "results.png", mediaType: "image/png", data: Data([1]))
    let manifest = try! Manifest(message: "The results list scrolls back to the top.", artifacts: [file])
    return SentFeedbackView(entry: SentFeedback(manifest, at: Date(timeIntervalSince1970: 1700000000)))
        .environment(\.locale, Locale(identifier: "en_US"))
        .environment(\.timeZone, TimeZone(secondsFromGMT: 0)!)
        .frame(width: 500, height: 340)
}
#endif
