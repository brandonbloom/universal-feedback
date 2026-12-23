import AppKit
import SwiftUI

/// The list under “To” while someone uses it.
struct DestinationSearch: Equatable {
    /// What they typed since they came to the field. Until then the list offers everything.
    var typed: String?
    var highlighted: Int?
    var closed = false
    var submitted = false
    /// What “To” said before they typed. Escape puts it back.
    var original: String?
}

/// “To”, as in a mail app: type an address, or pick a suggestion from the list under it.
struct DestinationField: View {
    @ObservedObject var model: Composer
    @FocusState.Binding var focused: Bool
    @Binding var search: DestinationSearch
    /// Pass nil to keep what is typed and go on to the message.
    let choose: (DestinationSuggestion?) -> Void
    /// Go to the message, whatever “To” says.
    let leave: () -> Void
    @State private var inspecting = false
    @State private var showingError = false

    private var suggestions: [DestinationSuggestion] {
        search.closed ? [] : model.destinationSuggestions(for: search.typed)
    }
    private var highlighted: DestinationSuggestion? {
        search.highlighted.flatMap { suggestions.indices.contains($0) ? suggestions[$0] : nil }
    }
    /// The rest of the highlighted suggestion. It isn’t part of the text until they accept it.
    private var completion: String? {
        guard focused, let typed = search.typed, !typed.isEmpty, typed == model.destinationText else { return nil }
        return highlighted?.rest(after: typed)
    }

    var body: some View {
        let error = model.destinationError(editing: focused && !search.submitted)
        FieldRow(label: "To") {
            if model.destination != nil {
                Label(model.receiverName, systemImage: "lock.fill").fontWeight(.medium)
                    .help("A retry goes to the same place")
                    .frame(maxWidth: .infinity, alignment: .leading)
                details
            } else {
                HStack(spacing: 5) {
                    if let plugin = model.matchedPlugin {
                        Image(systemName: plugin.icon.symbol)
                            .foregroundStyle(error == nil ? Color.secondary : Color.red)
                            .frame(width: 17)
                            .accessibilityLabel(plugin.name)
                            .help(plugin.name)
                    }
                    TextField("Email address or repository", text: Binding(get: { model.destinationText }, set: { enter($0) }))
                        .textFieldStyle(.plain).fontWeight(.medium)
                        .foregroundStyle(error == nil ? Color.primary : Color.red)
                        // No email content type. macOS would offer the person’s own address over this list.
                        .autocorrectionDisabled()
                        .overlay(alignment: .leading) {
                            if let completion {
                                HStack(spacing: 0) {
                                    Text(verbatim: search.typed ?? "").hidden()
                                    Text(verbatim: completion).foregroundStyle(.tertiary)
                                }
                                .fontWeight(.medium).fixedSize()
                                .frame(maxWidth: .infinity, alignment: .leading).clipped()
                                .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .focused($focused)
                        .accessibilityLabel("To")
                        .accessibilityHint("Type an email address or repository, or use the arrow keys for suggestions")
                        .onSubmit { submit() }
                        .onKeyPress(.downArrow) { move(1) }
                        .onKeyPress(.upArrow) { move(-1) }
                        .onKeyPress(keys: [.tab]) { $0.modifiers.isEmpty ? accept() : .ignored }
                        .onKeyPress(.rightArrow) { completion != nil && cursorAtEnd ? accept() : .ignored }
                        .onKeyPress(.escape) {
                            guard focused else { return .ignored }
                            if let original = search.original { model.enterDestination(original) }
                            leave()
                            return .handled
                        }
                        .onChange(of: focused) {
                            if focused {
                                // Typing replaces the last destination. Wait for a click to end, and
                                // leave text that the person just typed or dragged over alone.
                                RunLoop.main.perform(inModes: [.default]) {
                                    MainActor.assumeIsolated {
                                        guard focused, search.typed == nil, let editor, editor.selectedRange().length == 0 else { return }
                                        editor.selectAll(nil)
                                    }
                                }
                            } else {
                                model.finishDestination()
                                search = DestinationSearch()
                            }
                        }
                        // Leave room for the error button when the address is long.
                        .padding(.trailing, error == nil ? 0 : 24)
                }
                .padding(.vertical, 4)
                .background(alignment: .leading) { if !focused { token(error) } }
                .overlay(alignment: .leading) { if let error { errorButton(error) } }
                details
                Button("Show suggestions", systemImage: "chevron.down") {
                    let open = focused && !suggestions.isEmpty
                    search = DestinationSearch()
                    focused = !open
                }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(QuietIconStyle(size: 24))
                    .help("Show suggestions")
            }
        }
        .animation(.easeOut(duration: 0.12), value: focused)
    }

    /// The same shape as the icon and text, so the token sits exactly behind them.
    private var outline: some View {
        HStack(spacing: 5) {
            if model.matchedPlugin != nil { Color.clear.frame(width: 17, height: 1) }
            Text(verbatim: model.destinationText).fontWeight(.medium).lineLimit(1)
        }
        .hidden()
    }

    /// A finished destination reads as one thing, as an address does in Mail. Typing brings the text field back.
    @ViewBuilder private func token(_ error: String?) -> some View {
        if !model.destinationText.isEmpty {
            outline
                .padding(.trailing, error == nil ? 0 : 21).padding(.vertical, 4)
                .background {
                    Capsule().fill(error == nil ? Color.primary.opacity(0.07) : Color.red.opacity(0.1))
                        .padding(.horizontal, -8)
                }
        }
    }

    private func errorButton(_ error: String) -> some View {
        HStack(spacing: 5) {
            outline
            Button { showingError.toggle() } label: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .help(error)
            .accessibilityLabel("Destination error")
            .accessibilityValue(error)
            .popover(isPresented: $showingError) {
                Text(verbatim: error).frame(width: 240, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true).padding()
            }
        }
    }

    private var editor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }

    private var cursorAtEnd: Bool {
        guard let editor else { return false }
        return editor.selectedRange() == NSRange(location: (editor.string as NSString).length, length: 0)
    }

    private func enter(_ text: String) {
        guard text != model.destinationText else { return }
        let original = search.original ?? model.external?.url.absoluteString ?? model.destinationText
        model.enterDestination(text)
        search = DestinationSearch(typed: model.destinationText, original: original)
        // Return keeps a finished address or site, even if a longer one starts the same way.
        if !(model.unfinished ?? "").isEmpty, model.pendingMatches.isEmpty,
           !model.canFindSecurity, !suggestions.isEmpty { search.highlighted = 0 }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        search.closed = false
        let all = suggestions
        guard !all.isEmpty else { return .ignored }
        let next = ((search.highlighted ?? (step > 0 ? -1 : 0)) + step + all.count) % all.count
        search.highlighted = next
        AccessibilityNotification.Announcement(all[next].title).post()
        return .handled
    }

    private func accept() -> KeyPress.Result {
        guard let highlighted else { return .ignored }
        choose(highlighted)
        return .handled
    }

    private func submit() {
        search.submitted = true
        choose(highlighted)
    }

    @ViewBuilder private var details: some View {
        if let endpoint = model.receiver {
            Button { inspecting.toggle() } label: {
                Label("Destination details", systemImage: "info.circle")
            }
            .buttonStyle(QuietIconStyle(size: 24))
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
