import SwiftUI
@_spi(Apps) import UFBUI

/// Everything UFB has to ask before sending, in one place.
struct SendCheckPanel: View {
    @ObservedObject var model: Composer
    let checks: LocalSendChecks
    let send: (LocalSendChecks) -> Void

    var body: some View {
        let place = model.destinationText
        SendQuestionPanel(model.email == nil ? "Send to \(place)?" : "Email \(place)?", place: place,
                          action: model.email == nil ? "Send" : "Open Email", questions: checks.questions, remembers: true,
                          addScreenshot: checks.offersScreenshot ? {
                              // Adding returns to the draft, so the person sees the picture before it goes anywhere.
                              model.sendChecks = nil
                              model.capture.addSuggestion(to: model)
                          } : nil, back: { model.sendChecks = nil }) { answers in
            if let settled = model.answer(checks, with: answers) { send(settled) }
        }
    }
}

/// The app that goes along with the draft. The mark at the end leaves it out this once.
struct AppLine: View {
    @ObservedObject var model: Composer

    var body: some View {
        if let app = model.includedApp {
            HStack(spacing: 6) {
                Label { Text(verbatim: app.text).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: RuleKind.app.symbol) }
                    .accessibilityLabel("App details: \(app.text)")
                RemoveButton(name: "app details") { model.includesAppDetails = false }
                Spacer(minLength: 0)
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }
}

extension Composer {
    var fileMarks: FileMarks {
        FileMarks { [weak self] id in
            guard let self, report == nil, let file = draft.files.first(where: { $0.id == id }), PhotoLocation.isIn(file) else { return nil }
            // Send asks about this one, so nothing has happened to it yet.
            guard rule(.location) != .ask || draft.keepsLocation[id] != nil else { return nil }
            return AnyView(LocationMark(keeps: Binding(
                get: { self.keepsLocation(file) }, set: { self.draft.keepsLocation[id] = $0 })))
        }
    }
}
