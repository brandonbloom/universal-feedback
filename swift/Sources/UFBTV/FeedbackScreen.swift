#if os(tvOS)
import SwiftUI
import UFB

struct FeedbackScreen: View {
    @ObservedObject var model: FeedbackModel
    let send: Sender

    @State private var isTyping = false
    @State private var isShowingDetails = false
    @FocusState private var focus: Control?

    private enum Control { case message, picture, send }

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            HStack {
                Text("Feedback").font(.title2).accessibilityAddTraits(.isHeader)
                Spacer()
                // Above the message, so that Down from there goes to Send.
                if let details = model.draft?.details, !details.isEmpty {
                    Button("Details") { isShowingDetails = true }
                        .font(.callout)
                        .alert("Details", isPresented: $isShowingDetails) {
                            // The remote's Back button closes only an alert that has a cancel action.
                            Button("OK", role: .cancel) {}
                        } message: { Text(details) }
                }
            }
            .focusSection()
            HStack(alignment: .top, spacing: 60) {
                message
                if let data = model.draft?.screenshot, let image = UIImage(data: data) { picture(image) }
            }
            HStack(spacing: 40) {
                Spacer()
                if let problem = model.problem { Text(problem).foregroundStyle(.red) }
                Button(model.isSending ? "Sending…" : model.canRetry ? "Retry" : "Send") { model.submit(send) }
                    .focused($focus, equals: .send)
                    .disabled(model.draft?.isReady != true || model.isSending)
            }
            .font(.body)
            // Without this, Down from the message finds nothing below it.
            .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A cover is clear on tvOS, so the app would show through the words.
        .background { Rectangle().fill(.thickMaterial).ignoresSafeArea() }
        .onAppear {
            if model.draft?.message.isEmpty == true { isTyping = true }
            // Focus can move only once the screen is in place.
            else { DispatchQueue.main.async { focus = .send } }
        }
    }

    private var text: Binding<String> {
        Binding { model.draft?.message ?? "" } set: { model.draft?.message = $0 }
    }

    /// tvOS types on a screen of its own, so the message is a button that opens it. That leaves
    /// room to read the whole message here, where the system's own field shows one line.
    private var message: some View {
        Button { isTyping = true } label: {
            Text(text.wrappedValue.isEmpty ? "What happened?" : text.wrappedValue)
                .foregroundStyle(text.wrappedValue.isEmpty ? .secondary : .primary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(30)
        }
        .buttonStyle(.card)
        .frame(height: 430)
        .focused($focus, equals: .message)
        .disabled(model.isSending)
        .background {
            KeyboardField(text: text, placeholder: "What happened?", isTyping: $isTyping) {
                focus = model.draft?.hasWords == true ? .send : .message
            }
            .frame(width: 1, height: 1)
            .clipped()
            .opacity(0.01)
            .accessibilityHidden(true)
        }
    }

    private func picture(_ image: UIImage) -> some View {
        let isIncluded = model.draft?.includesScreenshot == true
        return Button { model.draft?.include(!isIncluded) } label: {
            VStack(spacing: 0) {
                Image(uiImage: image).resizable().scaledToFit().opacity(isIncluded ? 1 : 0.4)
                Label(isIncluded ? "Remove Screenshot" : "Add Screenshot", systemImage: isIncluded ? "xmark" : "plus")
                    .font(.callout)
                    .frame(height: 70)
            }
            .frame(width: 640)
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.card)
        .focused($focus, equals: .picture)
        .disabled(model.isSending)
    }
}

/// Opens tvOS's keyboard straight away, which SwiftUI's own field does only on a click.
private struct KeyboardField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    @Binding var isTyping: Bool
    let onEnd: () -> Void

    final class Field: UITextField {
        override var canBecomeFocused: Bool { false }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.placeholder = placeholder
        field.autocapitalizationType = .sentences
        field.returnKeyType = .done
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        guard isTyping, !field.isFirstResponder else { return }
        field.text = text
        // The field joins its window after this update.
        DispatchQueue.main.async { if !field.isFirstResponder { field.becomeFirstResponder() } }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: KeyboardField

        init(parent: KeyboardField) { self.parent = parent }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            return true
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            parent.text = field.text ?? ""
            // The message shows on its own button, so leave no faint copy behind it.
            field.text = nil
            parent.isTyping = false
            parent.onEnd()
        }
    }
}
#endif
