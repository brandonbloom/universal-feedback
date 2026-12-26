#if os(macOS)
import SwiftUI

/// Everything that only the person can say before sending, in one place.
@_spi(Apps) public struct SendQuestionPanel: View {
    let title, place, action: String
    let questions: [SendQuestion]
    let remembers: Bool
    /// Nil where there is no screenshot to offer.
    let addScreenshot: (() -> Void)?
    let back: () -> Void
    let send: (SendAnswers) -> Void
    @State private var answers = SendAnswers()

    /// - Parameters:
    ///   - place: What the questions call the place.
    ///   - action: What the main button says.
    ///   - remembers: Whether the person can choose the same answer for next time.
    public init(_ title: String, place: String, action: String, questions: [SendQuestion], remembers: Bool,
                addScreenshot: (() -> Void)? = nil, back: @escaping () -> Void, send: @escaping (SendAnswers) -> Void) {
        self.title = title
        self.place = place
        self.action = action
        self.questions = questions
        self.remembers = remembers
        self.addScreenshot = addScreenshot
        self.back = back
        self.send = send
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: title)
                .font(.headline).lineLimit(1).truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            ForEach(questions, id: \.self) { question in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: question.symbol).foregroundStyle(question.isWarning ? .orange : .secondary)
                        .frame(width: 18).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 7) {
                        SendQuestionRow(question: question, place: place, remembers: remembers, answers: $answers, addScreenshot: addScreenshot)
                    }
                    .toggleStyle(.checkbox)
                    Spacer(minLength: 0)
                }
            }
            HStack {
                Spacer()
                Button("Back to Draft", role: .cancel, action: back).keyboardShortcut(.cancelAction)
                Button(action) { send(answers) }
                    .mainButton().keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A second look asks its own questions.
        .onChange(of: questions) { answers = SendAnswers() }
        .accessibilityElement(children: .contain).accessibilityLabel("Before you send")
    }
}
#endif
