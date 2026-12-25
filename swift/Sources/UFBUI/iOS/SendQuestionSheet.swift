#if os(iOS)
import SwiftUI

/// Everything that only the person can say before sending, in one place.
@_spi(Apps) public struct SendQuestionSheet<Extra: View>: View {
    let title, place, action: String
    let questions: [SendQuestion]
    let remembers: Bool
    /// Nil where there is no screenshot to offer.
    let addScreenshot: (() -> Void)?
    let send: (SendAnswers) -> Void
    @ViewBuilder let extra: Extra
    @State private var answers = SendAnswers()
    @Environment(\.dismiss) private var dismiss

    /// - Parameters:
    ///   - place: What the questions call the place.
    ///   - action: What the main button says.
    ///   - remembers: Whether the person can choose the same answer for next time.
    public init(_ title: String, place: String, action: String, questions: [SendQuestion], remembers: Bool,
                addScreenshot: (() -> Void)? = nil, send: @escaping (SendAnswers) -> Void, @ViewBuilder extra: () -> Extra) {
        self.title = title
        self.place = place
        self.action = action
        self.questions = questions
        self.remembers = remembers
        self.addScreenshot = addScreenshot
        self.send = send
        self.extra = extra()
    }

    public var body: some View {
        NavigationStack {
            Form {
                ForEach(questions, id: \.self) { question in
                    Section {
                        SendQuestionRow(question: question, place: place, remembers: remembers, answers: $answers, addScreenshot: addScreenshot)
                            .listRowSeparator(.hidden)
                    }
                }
                extra
            }
            .listSectionSpacing(.compact)
            .navigationTitle(Text(verbatim: title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back to Draft", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action) { send(answers) }.mainButton()
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .presentationDetents(questions.count > 2 ? [.large] : [.medium, .large])
    }
}
#endif
