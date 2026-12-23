import SwiftUI

/// The lines at the end of an email, as in the Mac app. The settings hold the usual choice, and each draft can differ.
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

extension Report {
    func signature(_ defaults: UserDefaults = .standard) -> String? {
        signed ?? Signature.isUsual(defaults) ? Signature.text(defaults) : nil
    }
}

/// The signature where the email will have it, below everything else.
struct SignatureLine: View {
    @Binding var report: Report
    @AppStorage(Signature.textKey) private var text = EmailMessage.mention
    @AppStorage(Signature.usualKey) private var usual = true
    /// Web addresses read better without their beginnings. The email has them in full.
    private var shown: String {
        text.replacingOccurrences(of: #"https://(\S+?)/?(?=\s|$)"#, with: "$1", options: .regularExpression)
    }

    var body: some View {
        if report.signed ?? usual, !text.allSatisfy(\.isWhitespace) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(verbatim: shown).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Signature: \(text)")
                RemoveButton(name: "signature") { report.signed = false }
                Spacer(minLength: 0)
            }
        }
    }
}

struct SignatureMenu: View {
    @Binding var report: Report
    let settings: () -> Void
    @AppStorage(Signature.usualKey) private var usual = true

    var body: some View {
        Menu("Signature", systemImage: "signature") {
            Toggle("Include Signature", isOn: Binding(get: { report.signed ?? usual }, set: { report.signed = $0 }))
            Divider()
            Button("Signature Settings…", systemImage: "gearshape", action: settings)
        }
    }
}

struct SignatureSettings: View {
    @AppStorage(Signature.textKey) private var text = EmailMessage.mention
    @AppStorage(Signature.usualKey) private var usual = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Add to New Emails", isOn: $usual)
                    TextField("Signature", text: $text, prompt: Text("None"), axis: .vertical).lineLimit(2...5)
                    if text != EmailMessage.mention {
                        Button("Use the Original Signature") { text = EmailMessage.mention }
                    }
                } footer: { Text("You can still add it to one email, or leave it out.") }
            }
            .navigationTitle("Email Signature")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}
