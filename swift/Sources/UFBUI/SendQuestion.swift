import SwiftUI
import UFB

/// Something only the person can say before a draft leaves this device.
@_spi(Apps) public enum SendQuestion: Hashable, Sendable {
    /// A receiver the person hasn’t trusted would get files or app details.
    case place(String)
    /// A site where others may read this, or that sends it on to another host. The person hasn’t trusted it.
    case site(Site.Visibility?, to: String?)
    case missing(MissingAttachment)
    /// The value itself, because the person typed it.
    case secret(String)
    /// A text file that may hold a password or key.
    case secretFile(String)
    /// An email address, on its way to a receiver the person hasn’t trusted.
    case address
    case app(String)
    case locations([String])
    case size(megabytes: Int)
    /// The mail app opens without these files.
    case unattached([String])
    /// A new issue opens without these files.
    case unattachedIssue([String])
    /// The text is too long for the link that opens the issue.
    case paste
}

/// What the panel’s controls say.
@_spi(Apps) public struct SendAnswers: Equatable {
    public var keptSecrets: Set<String> = []
    public var includesApp = true
    public var includesLocations = false
    /// Rules to change for this place from now on.
    public var remembered: Set<RuleKind> = []
    public var trusts = false

    public init(keptSecrets: Set<String> = [], includesApp: Bool = true, includesLocations: Bool = false,
                remembered: Set<RuleKind> = [], trusts: Bool = false) {
        self.keptSecrets = keptSecrets
        self.includesApp = includesApp
        self.includesLocations = includesLocations
        self.remembered = remembered
        self.trusts = trusts
    }
}

@_spi(Apps) public extension SendQuestion {
    var isWarning: Bool {
        switch self {
        case .app, .locations, .place: false
        default: true
        }
    }

    var symbol: String {
        switch self {
        case .place: "desktopcomputer"
        case .site(.public, _): "globe"
        case .site(.private, _): "arrow.turn.up.right"
        case .site(nil, _): "questionmark.circle"
        case .missing: "photo.badge.exclamationmark"
        case .secret, .secretFile: "key"
        case .address: "at"
        case .app: RuleKind.app.symbol
        case .locations: RuleKind.location.symbol
        case .size: "externaldrive.badge.exclamationmark"
        case .unattached, .unattachedIssue: "paperclip"
        case .paste: "doc.on.clipboard"
        }
    }
}

/// One question and its controls, without a layout of its own.
struct SendQuestionRow: View {
    let question: SendQuestion
    let place: String
    /// Whether the person can choose the same answer for next time.
    var remembers = true
    @Binding var answers: SendAnswers
    /// Nil where the app has no screenshot to offer.
    var addScreenshot: (() -> Void)?

    @ViewBuilder var body: some View {
        switch question {
        case .place(let address):
            Text(verbatim: address).monospaced().textSelection(.enabled)
            trust
        case .site(let visibility, let host):
            text(Self.readers(visibility, host: host, place: place))
            trust
        case .missing(let missing):
            text(missing.rawValue)
            if let addScreenshot { Button("Add Screenshot", action: addScreenshot) }
        case .secret(let value):
            text("This looks like a password or key.")
            Text(verbatim: value).monospaced().lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
            choice("Password or key", yes: "Keep", no: "Remove", isOn: Binding(
                get: { answers.keptSecrets.contains(value) },
                set: { if $0 { answers.keptSecrets.insert(value) } else { answers.keptSecrets.remove(value) } }))
        case .secretFile(let name): text("\(name) may contain a password or key.")
        case .address: text("Your feedback includes an email address.")
        case .app(let app):
            text(app)
            choice("App details", yes: "Include", no: "Leave Out", isOn: $answers.includesApp)
            remember(.app)
        case .locations(let names):
            text(names.count == 1 ? "\(names[0]) says where it was taken." : "\(names.count) photos say where they were taken.")
            choice("Photo locations", yes: "Include", no: "Leave Out", isOn: $answers.includesLocations)
            remember(.location)
        case .size(let megabytes): text("This email is about \(megabytes) MB. Many mail services stop at 20 MB.")
        case .unattached(let names):
            text("Your mail app can’t take files from UFB. Drag \(names.formatted()) into the email from the Finder window that opens.")
        case .unattachedIssue(let names):
            text("Drag \(names.formatted()) into the issue from the Finder window that opens.")
        case .paste: text("This is too long for a link. UFB copies it for you to paste into the issue.")
        }
    }

    static func readers(_ visibility: Site.Visibility?, host: String?, place: String) -> String {
        let readers: String? = switch visibility {
        case .public: "Anyone can read what you send to \(place)."
        case .private: nil
        case nil: "\(place) doesn’t say who can read what you send."
        }
        return [readers, host.map { "It goes to \($0)." }].compactMap { $0 }.joined(separator: " ")
    }

    /// What the question is about. On iPhone and iPad its icon goes in the same row of the form.
    private func text(_ words: String) -> some View {
        #if os(iOS)
        Label {
            Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: question.symbol).foregroundStyle(question.isWarning ? .orange : .secondary).accessibilityHidden(true)
        }
        #else
        Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
        #endif
    }

    @ViewBuilder private var trust: some View {
        if remembers { Toggle(isOn: $answers.trusts) { Text(verbatim: "Trust \(place) from now on") } }
    }

    private func choice(_ title: String, yes: String, no: String, isOn: Binding<Bool>) -> some View {
        Picker(title, selection: isOn) {
            Text(verbatim: no).tag(false)
            Text(verbatim: yes).tag(true)
        }
        .pickerStyle(.segmented).labelsHidden()
        #if os(macOS)
        .fixedSize()
        #endif
    }

    @ViewBuilder private func remember(_ kind: RuleKind) -> some View {
        if remembers {
            Toggle(isOn: Binding(
                get: { answers.remembered.contains(kind) },
                set: { if $0 { answers.remembered.insert(kind) } else { answers.remembered.remove(kind) } }
            )) { Text(verbatim: "Do this for \(place) from now on") }
        }
    }
}

/// The shared sign for something taken out: a black bar, as on a printed page.
struct RemovedBar: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 16, height: 6).accessibilityHidden(true)
    }
}

/// Says on a photo what happens to its location. Its tip can change that for this draft.
@_spi(Apps) public struct LocationMark: View {
    @Binding var keeps: Bool
    @State private var open = false

    public init(keeps: Binding<Bool>) { _keeps = keeps }

    private var title: String { keeps ? "Location included" : "Location removed" }

    public var body: some View {
        Button { open.toggle() } label: {
            Group { if keeps { Image(systemName: "location.fill").font(.caption) } else { RemovedBar() } }
                .foregroundStyle(.white)
                .frame(width: 26, height: 20)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                #if os(iOS)
                .frame(width: 44, height: 44)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .padding(-7) // The sign stays in its corner, inside a larger place to tap.
        #endif
        .help(title)
        .accessibilityLabel(title)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            HStack(spacing: 10) {
                Text(verbatim: title)
                Button(keeps ? "Remove" : "Put Back") {
                    open = false
                    keeps.toggle()
                }
            }
            #if os(iOS)
            .padding(16)
            .presentationCompactAdaptation(.popover)
            #else
            .padding(10)
            #endif
        }
    }
}
