import SwiftUI

/// The lines at the end of an email. Settings holds the usual choice, and each draft can differ.
enum Signature {
    static let textKey = "emailSignature"
    /// On unless the person turned it off. Older versions kept the same choice under this name.
    static let usualKey = EmailMessage.mentionKey

    static func text(_ defaults: UserDefaults = .standard) -> String? {
        let text = (defaults.string(forKey: textKey) ?? EmailMessage.mention).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func isUsual(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: usualKey) as? Bool ?? true
    }
}

extension Draft {
    func signature(_ defaults: UserDefaults = .standard) -> String? {
        signed ?? Signature.isUsual(defaults) ? Signature.text(defaults) : nil
    }
}

/// The signature where the email will have it, below everything else.
struct SignatureLine: View {
    @Binding var draft: Draft
    @AppStorage(Signature.textKey) private var text = EmailMessage.mention
    @AppStorage(Signature.usualKey) private var usual = true
    @State private var hovering = false

    var body: some View {
        if draft.signed ?? usual, !text.allSatisfy(\.isWhitespace) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Signature: \(text)")
                RemoveButton(name: "signature") { draft.signed = false }
                    .opacity(hovering ? 1 : 0)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
        }
    }
}

struct SignatureMenu: View {
    @Binding var draft: Draft
    let settings: () -> Void
    @AppStorage(Signature.usualKey) private var usual = true

    var body: some View {
        Menu {
            Toggle("Include Signature", isOn: Binding(get: { draft.signed ?? usual }, set: { draft.signed = $0 }))
            Divider()
            Button("Signature Settings…", action: settings)
        } label: {
            Label("Signature", systemImage: "signature")
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .help("Signature")
        .fixedSize()
    }
}

struct SignatureSettings: View {
    @AppStorage(Signature.textKey) private var text = EmailMessage.mention
    @AppStorage(Signature.usualKey) private var usual = true

    var body: some View {
        Section {
            Toggle("Add a signature to new emails", isOn: $usual)
            // Emails are plain text, so this is too. It has room for a name, a role and a few links.
            TextEditor(text: $text)
                .font(.body).lineSpacing(2)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 5).padding(.vertical, 8)
                .frame(height: 130)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.separator))
                .accessibilityLabel("Signature")
            if text != EmailMessage.mention {
                Button("Use the Original Signature") { text = EmailMessage.mention }
            }
        } header: {
            Text("Email signature")
        }
    }
}
