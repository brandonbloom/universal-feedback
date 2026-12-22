import AppKit
import SwiftUI

/// “To”, as in a mail app: type an address, or pick a suggestion from the list under it.
struct DestinationField: View {
    @ObservedObject var model: Composer
    @FocusState.Binding var focused: Bool
    @Binding var highlighted: Int?
    /// Pass nil to keep what is typed and go on to the message.
    let choose: (DestinationSuggestion?) -> Void
    @State private var inspecting = false

    var body: some View {
        HStack(spacing: 8) {
            Text("To").foregroundStyle(.secondary)
            if model.destination != nil {
                Label(model.receiverName, systemImage: "lock.fill").font(.headline)
                details
                Spacer()
            } else {
                TextField("Email address", text: Binding(get: { model.destinationText }, set: { enter($0) }))
                    .textFieldStyle(.plain).fontWeight(.semibold)
                    .textContentType(.emailAddress).autocorrectionDisabled()
                    .focused($focused)
                    .accessibilityLabel("To")
                    .accessibilityHint("Type an email address, or use the arrow keys for suggestions")
                    .onSubmit { submit() }
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.escape) {
                        guard focused, model.unfinished == nil else { return .ignored }
                        choose(nil)
                        return .handled
                    }
                    .onChange(of: focused) {
                        // The first keystroke can come before this, so keep its highlight.
                        if focused {
                            // Typing replaces the last destination.
                            DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                        } else {
                            highlighted = nil
                        }
                    }
                details
                Button("Show suggestions", systemImage: "chevron.down") { focused.toggle() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Show suggestions")
            }
        }
    }

    private func enter(_ text: String) {
        guard text != model.destinationText else { return }
        model.enterDestination(text)
        let typing = !(model.unfinished ?? "").isEmpty
        highlighted = typing && !model.destinationSuggestions.isEmpty ? 0 : nil
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let count = model.destinationSuggestions.count
        guard count > 0 else { return .ignored }
        highlighted = ((highlighted ?? (step > 0 ? -1 : 0)) + step + count) % count
        return .handled
    }

    private func submit() {
        let suggestions = model.destinationSuggestions
        choose(highlighted.flatMap { suggestions.indices.contains($0) ? suggestions[$0] : nil })
    }

    @ViewBuilder private var details: some View {
        if let endpoint = model.receiver {
            Button { inspecting.toggle() } label: {
                Label("Destination details", systemImage: "info.circle").labelStyle(.iconOnly)
            }
            .buttonStyle(.plain)
            .help("Show destination address")
            .popover(isPresented: $inspecting) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.receiverName).font(.headline)
                    Text(verbatim: endpoint.absoluteString).monospaced().textSelection(.enabled)
                    Text(model.approvesMessage ? "Codex can act on your message. Attachments are context only." :
                         "This receiver runs on your Mac. Check who can access it before sharing files.")
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(width: 260, alignment: .leading).padding()
            }
        }
    }
}
