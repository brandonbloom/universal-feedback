import SwiftUI
import UFB
@_spi(Apps) import UFBUI

/// Everything the person can set, from the gear in the feedback list.
struct SettingsSheet: View {
    @ObservedObject var choices: Choices
    let signIns: SignIns
    let signedOut: () -> Void
    @Environment(\.dismiss) private var dismiss
    /// Email, signatures and a choice of places mean nothing in an app with one tracker.
    private var fixed: Bool { Trackers.only != nil }

    var body: some View {
        NavigationStack {
            List {
                if !fixed {
                    Section {
                        NavigationLink { SignatureForm() } label: { Label("Signature", systemImage: "signature") }
                        NavigationLink { DestinationList(choices: choices) } label: { Label("Destinations", systemImage: "tray.full") }
                    }
                }
                Section("Rules") {
                    ForEach(RuleKind.allCases, id: \.self) { kind in
                        NavigationLink {
                            RuleSettings(choices: choices, kind: kind)
                                .navigationTitle(kind.name).navigationBarTitleDisplayMode(.inline)
                        } label: {
                            LabeledContent { Text(choices.usual(kind).name) } label: { Label(kind.name, systemImage: kind.symbol) }
                        }
                    }
                }
                if !fixed || !signIns.all.isEmpty {
                    Section("Other") {
                        if !signIns.all.isEmpty {
                            NavigationLink { AccountList(signIns: signIns, signedOut: signedOut) } label: {
                                Label("Accounts", systemImage: "person.crop.circle")
                            }
                        }
                        if !fixed {
                            NavigationLink {
                                ProviderSettings(plugins: DestinationPlugin.builtIns.sorted { $0.name < $1.name }) {}
                                    .navigationTitle("Providers").navigationBarTitleDisplayMode(.inline)
                            } label: { Label("Providers", systemImage: "puzzlepiece.extension") }
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Everywhere the person has sent feedback. To suggests from the same list.
struct DestinationList: View {
    enum Order: String, CaseIterable { case recent = "Last Sent", name = "Name" }

    @ObservedObject var choices: Choices
    @State private var search = ""
    @State private var order = Order.recent

    private var shown: [KnownDestination] {
        let words = search.trimmingCharacters(in: .whitespaces)
        let found = choices.destinations.filter {
            words.isEmpty || $0.name.localizedStandardContains(words) || $0.address.localizedStandardContains(words)
        }
        return order == .recent ? found : found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List(shown) { place in
            NavigationLink { DestinationPage(choices: choices, id: place.id) } label: {
                HStack(spacing: 10) {
                    DestinationGlyph(place.icon).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
                    Text(verbatim: place.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if let last = place.last { Text(verbatim: last.brief).font(.subheadline).foregroundStyle(.secondary).fixedSize() }
                    if place.isSite { VisibilityIcon(visibility: place.visibility, trusted: place.trusted).font(.callout) }
                }
            }
            .swipeActions { Button("Remove", role: .destructive) { choices.forget(place.id) } }
        }
        .overlay {
            if choices.destinations.isEmpty { ContentUnavailableView("No Destinations", systemImage: "tray") }
            else if shown.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .searchable(text: $search)
        .navigationTitle("Destinations")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if choices.destinations.count > 1 {
                Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort By", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                }
            }
        }
    }
}

/// One destination and its rules.
struct DestinationPage: View {
    @ObservedObject var choices: Choices
    let id: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let known = choices[id] {
            Form {
                Section {
                    Label { Text(verbatim: known.address).textSelection(.enabled) } icon: { DestinationGlyph(known.icon) }
                    if let place = known.place {
                        VisibilityRow(visibility: place.visibility, trusted: known.trusted)
                        if let host = place.forwards { LabeledContent("Feedback Goes To") { Text(verbatim: host) } }
                        if place.takesTrust { TrustToggle(choices: choices, place: place) }
                    }
                }
                Section("Rules") {
                    ForEach(RuleKind.allCases, id: \.self) { kind in
                        Picker(kind.name, selection: Binding(
                            get: { choices[id]?[kind] }, set: { choices.setRule($0, kind, for: id, name: known.name) })) {
                            Text("Everywhere Else (\(choices.usual(kind).name))").tag(Choice?.none)
                            Divider()
                            ForEach(Choice.allCases, id: \.self) { Text($0.name).tag(Choice?.some($0)) }
                        }
                    }
                }
                Section {
                    if let last = known.last {
                        LabeledContent("Last Sent") { Text(last, format: .dateTime.month().day().year()) }
                        LabeledContent("Sent") { Text(known.count, format: .number) }
                    }
                    Button("Remove Destination", role: .destructive) {
                        dismiss()
                        choices.forget(id)
                    }
                }
            }
            .navigationTitle(Text(verbatim: known.name))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct VisibilityRow: View {
    let visibility: Site.Visibility?
    let trusted: Bool

    var body: some View {
        LabeledContent("Visibility") {
            HStack(spacing: 6) {
                VisibilityIcon(visibility: visibility, trusted: trusted).accessibilityHidden(true)
                Text(visibility == .private ? "Private" : visibility == .public ? "Public" : "Not Stated")
            }
        }
    }
}

struct TrustToggle: View {
    @ObservedObject var choices: Choices
    let place: SendPlace

    var body: some View {
        Toggle("Trust This Destination", isOn: Binding(
            get: { choices.trusts(place.key) }, set: { choices.setTrust($0, for: place.key, name: place.name) }))
    }
}

#if DEBUG
extension Choices {
    /// Made-up destinations for previews and samples.
    static var sample: Choices {
        let choices = Choices(), day: TimeInterval = 86_400
        func site(_ host: String, _ visibility: Site.Visibility?) -> String {
            KnownDestination.id(site: URL(string: "https://" + host)!, visibility: visibility)
        }
        func add(_ id: String, _ name: String, _ days: Double) {
            choices.record(id, name: name, at: Date(timeIntervalSince1970: 1_798_000_000 - days * day))
        }
        add(site("catalog.example", .private), "catalog.example", 0)
        add(site("board.example", .public), "board.example", 2)
        for (address, days) in [("support@shop.example", 1.0), ("sam@example.org", 3), ("help@reader.example", 27)] {
            add(KnownDestination.id(email: address), address, days)
        }
        add(site("maps.example", .public), "maps.example", 12)
        add(site("feedback.example", nil), "feedback.example", 40)
        choices.setTrust(true, for: site("maps.example", .public), name: "maps.example")
        choices.setRule(.always, .location, for: site("maps.example", .public), name: "maps.example")
        return choices
    }
}
#endif
