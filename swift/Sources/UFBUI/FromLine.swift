import SwiftUI

/// Who a report comes from. The identity spec calls this the From line.
@_spi(Apps) public struct Sender: Equatable {
    public static let anonymous = "anonymous"
    /// The symbol for an account that the receiver checks.
    public static let account = "person.crop.circle.badge.checkmark"

    /// What the receiver learns by itself, such as an account, whatever the person types.
    public struct Known: Equatable {
        let name, icon: String

        public init(name: String, icon: String) {
            self.name = name
            self.icon = icon
        }

        public static let email = Known(name: "Your email address", icon: "envelope")
    }

    public var known: Known?
    /// What the person calls themselves. Nobody checks it.
    public var name: String?
    /// The receiver learns who sent this whatever the person chooses.
    public var alwaysKnown: Bool

    public init(known: Known? = nil, name: String? = nil, alwaysKnown: Bool = false) {
        self.known = known
        self.name = name
        self.alwaysKnown = alwaysKnown
    }

    public var isAnonymous: Bool { name == Self.anonymous }
    /// A promise that can’t be kept at this destination.
    public var brokenPromise: Bool { isAnonymous && (alwaysKnown || known != nil) }
    public static let brokenPromiseNote = "This destination learns who you are, so the report can’t be anonymous. Choose something else in From."

    public var text: String {
        switch (known, name) {
        case (let known?, let name?) where !isAnonymous: "\(known.name), as \(name)"
        case (let known?, _): known.name
        case (nil, let name?): isAnonymous ? "Anonymous" : name
        case (nil, nil): "No name"
        }
    }

    public var icon: String { known?.icon ?? (isAnonymous ? "theatermasks" : name == nil ? "person.crop.circle.dashed" : "pencil") }

    /// One line, or nil if nothing is left. Anyone who types “Anonymous” means it.
    public static func name(typed text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        return words.caseInsensitiveCompare(anonymous) == .orderedSame ? anonymous : String(words.prefix(100))
    }
}

/// “From”, under “To”. Show it only when it matters.
@_spi(Apps) public struct FromLine<Accounts: View>: View {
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

    public init(sender: Sender, note: String? = nil, clear: (() -> Void)?, rename: @escaping (String?) -> Void,
                @ViewBuilder accounts: () -> Accounts) {
        self.sender = sender
        self.note = note
        self.clear = clear
        self.rename = rename
        self.accounts = accounts()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            FieldRow(label: "From") {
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
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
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
        }
    }
}
