import SwiftUI

/// Everything UFB has to ask before sending, in one place.
struct SendCheckPanel: View {
    @ObservedObject var model: Composer
    let checks: LocalSendChecks
    let send: (LocalSendChecks) -> Void
    @State private var answers = SendAnswers()

    private var place: String { model.destinationText }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: model.email == nil ? "Send to \(place)?" : "Email \(place)?")
                .font(.headline).lineLimit(1).truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            ForEach(checks.questions, id: \.self) { question in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: question.symbol).foregroundStyle(question.isWarning ? .orange : .secondary)
                        .frame(width: 18).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 7) {
                        SendQuestionRow(question: question, place: place, answers: $answers, addScreenshot: checks.offersScreenshot ? {
                            // Adding returns to the draft, so the person sees the picture before it goes anywhere.
                            model.sendChecks = nil
                            model.capture.addSuggestion(to: model)
                        } : nil)
                    }
                    .toggleStyle(.checkbox)
                    Spacer(minLength: 0)
                }
            }
            HStack {
                Spacer()
                Button("Back to Draft", role: .cancel) { model.sendChecks = nil }.keyboardShortcut(.cancelAction)
                Button(model.email == nil ? "Send" : "Open Email") {
                    if let settled = model.answer(checks, with: answers) { send(settled) }
                }
                .mainButton().keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A second look asks its own questions.
        .onChange(of: checks.questions) { answers = SendAnswers() }
        .accessibilityElement(children: .contain).accessibilityLabel("Before you send")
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
