import SwiftUI

/// Everything UFB has to ask before sending, in one place.
struct SendCheckPanel: View {
    @ObservedObject var model: Composer
    let checks: LocalSendChecks
    let send: (LocalSendChecks) -> Void
    @State private var answers = SendAnswers()

    private var place: String { model.destinationText }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: model.email == nil ? "Send to \(place)?" : "Email \(place)?")
                .font(.headline).lineLimit(1).truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            ForEach(checks.questions, id: \.self) { question in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: Self.symbol(question)).foregroundStyle(Self.isWarning(question) ? .orange : .secondary)
                        .frame(width: 18).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 7) { row(question) }
                    Spacer(minLength: 0)
                }
            }
            HStack {
                Spacer()
                Button("Back to Draft", role: .cancel) { model.sendChecks = nil }.keyboardShortcut(.cancelAction)
                Button(model.email == nil ? "Send" : "Open Email") {
                    if let settled = model.answer(checks, with: answers) { send(settled) }
                }
                .mainButton().keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A second look asks its own questions.
        .onChange(of: checks.questions) { answers = SendAnswers() }
        .accessibilityElement(children: .contain).accessibilityLabel("Before you send")
    }

    private static func isWarning(_ question: SendQuestion) -> Bool {
        switch question {
        case .app, .locations, .place: false
        default: true
        }
    }

    private static func symbol(_ question: SendQuestion) -> String {
        switch question {
        case .place: "desktopcomputer"
        case .missing: "photo.badge.exclamationmark"
        case .secret, .secretFile: "key"
        case .address: "at"
        case .app: RuleKind.app.symbol
        case .locations: RuleKind.location.symbol
        case .size: "externaldrive.badge.exclamationmark"
        case .unattached: "paperclip"
        }
    }

    @ViewBuilder private func row(_ question: SendQuestion) -> some View {
        switch question {
        case .place(let address):
            VStack(alignment: .leading, spacing: 7) {
                Text(verbatim: address).monospaced().textSelection(.enabled)
                Toggle(isOn: $answers.trusts) { Text(verbatim: "Trust \(place) from now on") }.toggleStyle(.checkbox)
            }
        case .missing(let missing):
            text(missing.rawValue)
            if checks.offersScreenshot {
                // Adding returns to the draft, so the person sees the picture before it goes anywhere.
                Button("Add Screenshot") {
                    model.sendChecks = nil
                    model.capture.addSuggestion(to: model)
                }
            }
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
        }
    }

    private func text(_ words: String) -> some View {
        Text(verbatim: words).fixedSize(horizontal: false, vertical: true)
    }

    private func choice(_ title: String, yes: String, no: String, isOn: Binding<Bool>) -> some View {
        Picker(title, selection: isOn) {
            Text(verbatim: no).tag(false)
            Text(verbatim: yes).tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }

    private func remember(_ kind: RuleKind) -> some View {
        Toggle(isOn: Binding(
            get: { answers.remembered.contains(kind) },
            set: { if $0 { answers.remembered.insert(kind) } else { answers.remembered.remove(kind) } }
        )) { Text(verbatim: "Do this for \(place) from now on") }
            .toggleStyle(.checkbox)
    }
}

/// The app that goes along with the draft. The mark at the end leaves it out this once.
struct AppLine: View {
    @ObservedObject var model: Composer

    var body: some View {
        if let app = model.includedApp {
            HStack(spacing: 6) {
                Label { Text(verbatim: app.text).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: RuleKind.app.symbol) }
                    .accessibilityLabel("App details: \(app.text)")
                RemoveButton(name: "app details") { model.includesAppDetails = false }
                Spacer(minLength: 0)
            }
            .font(.callout).foregroundStyle(.secondary)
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
struct LocationMark: View {
    @Binding var keeps: Bool
    @State private var open = false

    private var title: String { keeps ? "Location included" : "Location removed" }

    var body: some View {
        Button { open.toggle() } label: {
            Group { if keeps { Image(systemName: "location.fill").font(.caption) } else { RemovedBar() } }
                .foregroundStyle(.white)
                .frame(width: 26, height: 20)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            .padding(10)
        }
    }
}

extension Composer {
    var fileMarks: FileMarks {
        FileMarks { [weak self] id in
            guard let self, report == nil, let file = draft.files.first(where: { $0.id == id }), PhotoLocation.isIn(file) else { return nil }
            // Send asks about this one, so nothing has happened to it yet.
            guard rule(.location) != .ask || draft.keepsLocation[id] != nil else { return nil }
            return AnyView(LocationMark(keeps: Binding(
                get: { self.keepsLocation(file) }, set: { self.draft.keepsLocation[id] = $0 })))
        }
    }
}
