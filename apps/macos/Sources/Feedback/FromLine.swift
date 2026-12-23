import SwiftUI

/// Who a report comes from. The identity spec calls this the From line.
struct Sender: Equatable {
    static let anonymous = "anonymous"
    /// The symbol for an account that the receiver checks.
    static let account = "person.crop.circle.badge.checkmark"

    /// What the receiver learns by itself, such as an account, whatever the person types.
    struct Known: Equatable {
        let name, icon: String
        static let email = Known(name: "Your email address", icon: "envelope")
    }

    var known: Known?
    /// What the person calls themselves. Nobody checks it.
    var name: String?
    /// The receiver learns who sent this whatever the person chooses.
    var alwaysKnown = false

    var isAnonymous: Bool { name == Self.anonymous }
    /// A promise that can’t be kept at this destination.
    var brokenPromise: Bool { isAnonymous && (alwaysKnown || known != nil) }
    static let brokenPromiseNote = "This destination learns who you are, so the report can’t be anonymous. Choose something else in From."

    var text: String {
        switch (known, name) {
        case (let known?, let name?) where !isAnonymous: "\(known.name), as \(name)"
        case (let known?, _): known.name
        case (nil, let name?): isAnonymous ? "Anonymous" : name
        case (nil, nil): "No name"
        }
    }

    var icon: String { known?.icon ?? (isAnonymous ? "theatermasks" : name == nil ? "person.crop.circle.dashed" : "pencil") }

    /// One line, or nil if nothing is left. Anyone who types “Anonymous” means it.
    static func name(typed text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        return words.caseInsensitiveCompare(anonymous) == .orderedSame ? anonymous : String(words.prefix(100))
    }
}

/// “From”, under “To”. Show it only when it matters.
struct FromLine<Accounts: View>: View {
    let sender: Sender
    var note: String?
    /// Leave out the account and any typed name. Nil if the receiver always learns the account.
    let clear: (() -> Void)?
    /// Nil removes the typed name.
    let rename: (String?) -> Void
    /// Buttons for accounts and signing in.
    @ViewBuilder let accounts: Accounts
    @State private var typing = false
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            FromRow {
                Menu {
                    accounts
                    if let clear { Button("No Name", systemImage: "person.crop.circle.dashed", action: clear) }
                    else if sender.name != nil { Button("Remove Name", systemImage: "xmark") { rename(nil) } }
                    Button("Type a Name…", systemImage: "pencil") {
                        typed = sender.isAnonymous ? "" : sender.name ?? ""
                        typing = true
                    }
                    if !sender.alwaysKnown {
                        Button("Anonymous", systemImage: "theatermasks") { rename(Sender.anonymous) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Label { Text(verbatim: sender.text).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: sender.icon) }
                            .foregroundStyle(sender.known == nil && sender.name == nil ? .secondary : .primary)
                        #if !os(macOS)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small).foregroundStyle(.secondary)
                        #endif
                    }
                }
                #if os(macOS)
                .menuStyle(.button).buttonStyle(.plain).fixedSize()
                #else
                .tint(.primary)
                .frame(minHeight: 44)
                #endif
                .accessibilityLabel("From")
                .accessibilityValue(sender.known == nil && sender.name != nil && !sender.isAnonymous
                                    ? "\(sender.text), typed name" : sender.text)
            }
            if let note = sender.brokenPromise ? Sender.brokenPromiseNote : note {
                Text(verbatim: note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    .padding(.leading, DraftLayout.margin + DraftLayout.label).padding(.trailing, DraftLayout.margin)
                    .padding(.bottom, 8)
                    #endif
            }
        }
        .alert("Who is this from?", isPresented: $typing) {
            TextField("Name", text: $typed)
            Button("Done") { rename(Sender.name(typed: typed)) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Type anything, such as Sam from the front desk. The person who reads this can’t check it.") }
    }
}

private struct FromRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        FieldRow(label: "From") { content }
        #else
        HStack(spacing: 8) {
            Text("From").foregroundStyle(.secondary).accessibilityHidden(true)
            content
            Spacer(minLength: 0)
        }
        #endif
    }
}
