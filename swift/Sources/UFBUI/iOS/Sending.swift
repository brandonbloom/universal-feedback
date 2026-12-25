#if os(iOS)
import SwiftUI

/// Everything that only the person can say before sending, in one place.
@_spi(Apps) public struct SendQuestionSheet<Extra: View>: View {
    let title, place, action: String
    let questions: [SendQuestion]
    let remembers: Bool
    let send: (SendAnswers) -> Void
    @ViewBuilder let extra: Extra
    @State private var answers = SendAnswers()
    @Environment(\.dismiss) private var dismiss

    /// - Parameters:
    ///   - place: What the questions call the place.
    ///   - action: What the main button says.
    ///   - remembers: Whether the person can choose the same answer for next time.
    public init(_ title: String, place: String, action: String, questions: [SendQuestion], remembers: Bool,
                send: @escaping (SendAnswers) -> Void, @ViewBuilder extra: () -> Extra) {
        self.title = title
        self.place = place
        self.action = action
        self.questions = questions
        self.remembers = remembers
        self.send = send
        self.extra = extra()
    }

    public var body: some View {
        NavigationStack {
            Form {
                ForEach(questions, id: \.self) { question in
                    Section {
                        SendQuestionRow(question: question, place: place, remembers: remembers, answers: $answers)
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

/// Says that feedback arrived, then closes itself.
@_spi(Apps) public struct SentConfirmation<Buttons: View>: View {
    let title: String
    let detail: String?
    let finish: () -> Void
    @ViewBuilder let buttons: Buttons
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase

    public init(_ title: String, detail: String? = nil, finish: @escaping () -> Void, @ViewBuilder buttons: () -> Buttons) {
        self.title = title
        self.detail = detail
        self.finish = finish
        self.buttons = buttons()
    }

    public var body: some View {
        VStack(spacing: 14) {
            SentMark()
            VStack(spacing: 4) {
                Text(verbatim: title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            HStack(spacing: 12) {
                buttons
                Button("Done", action: finish).mainButton()
            }.controlSize(.large).padding(.top, 6)
        }
        .padding()
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(detail == nil ? 250 : 270)])
        .task(id: phase == .active && !voiceOver) {
            guard phase == .active, !voiceOver else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled, phase == .active, !voiceOver else { return }
            finish()
        }
    }
}

/// A check that lands with a small bounce and a tap in the hand.
private struct SentMark: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false

    var body: some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
            .scaleEffect(landed || still ? 1 : 0.4).opacity(landed || still ? 1 : 0)
            .accessibilityHidden(true)
            .sensoryFeedback(.success, trigger: landed)
            .onAppear { withAnimation(.bouncy(duration: 0.45, extraBounce: 0.15)) { landed = true } }
    }
}
#endif
