import SwiftUI
import UFB
@_spi(Apps) import UFBUI

extension DestinationPlugin {
    static let localReceiver = DestinationPlugin(
        id: "local", name: DestinationIcon.local.name, scheme: "http",
        patterns: ["127.0.0.1:port", "http://127.0.0.1:port"]
    ) { text in
        guard let match = text.wholeMatch(of: #/(?:http:\/\/)?127\.0\.0\.1:(\d+)/?/#),
              let endpoint = LocalReceiver.endpoint(port: String(match.1)) else { return [] }
        return [("127.0.0.1:\(match.1)", endpoint)]
    }

    static var macPlugins: [DestinationPlugin] {
        (builtIns + [.localReceiver]).sorted { $0.name < $1.name }
    }
}

/// Everywhere the person has sent feedback. To suggests from the same list.
struct DestinationList: View {
    enum Order: String, CaseIterable { case recent = "Last Sent", name = "Name" }

    @ObservedObject var choices: Choices
    let filter: String
    let open: (String) -> Void
    @State private var order = Order.recent

    private var shown: [KnownDestination] {
        let words = filter.trimmingCharacters(in: .whitespaces)
        let found = choices.destinations.filter {
            words.isEmpty || $0.name.localizedStandardContains(words) || $0.address.localizedStandardContains(words)
        }
        return order == .recent ? found : found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Form {
            if shown.count > 1 {
                Picker("Sort By", selection: $order) {
                    ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            ForEach(shown) { place in
                Button { open(place.id) } label: {
                    HStack(spacing: 9) {
                        DestinationGlyph(place.icon).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                        Text(verbatim: place.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        if let last = place.last {
                            Text(last, format: .dateTime.month(.abbreviated).day().year()).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { Button("Remove", role: .destructive) { choices.forget(place.id) } }
            }
        }
        .formStyle(.grouped)
        .overlay {
            if shown.isEmpty {
                ContentUnavailableView(choices.destinations.isEmpty ? "No Destinations" : "No Results", systemImage: "tray")
            }
        }
    }
}

/// One destination and its rules.
struct DestinationPage: View {
    @ObservedObject var choices: Choices
    let id: String
    let back: () -> Void

    var body: some View {
        if let place = choices[id] {
            Form {
                Section {
                    HStack(spacing: 8) {
                        Button("Back to Destinations", systemImage: "chevron.left", action: back)
                            .labelStyle(.iconOnly).buttonStyle(.borderless).keyboardShortcut("[", modifiers: .command)
                            .help("Back to Destinations")
                        Label { Text(verbatim: place.address).fontWeight(.medium).textSelection(.enabled) } icon: { DestinationGlyph(place.icon) }
                    }
                    if let last = place.last {
                        LabeledContent("Last Sent") { Text(last, format: .dateTime.month().day().year()) }
                        LabeledContent("Sent") { Text(place.count, format: .number) }
                    }
                    if place.icon == .local || place.icon == .github {
                        Toggle("Trust This Destination", isOn: Binding(
                            get: { place.trusted }, set: { choices.setTrust($0, for: id, name: place.name) }))
                    }
                }
                Section("Rules") {
                    ForEach(RuleKind.allCases, id: \.self) { kind in
                        Picker(kind.name, selection: Binding(
                            get: { choices[id]?[kind] }, set: { choices.setRule($0, kind, for: id, name: place.name) })) {
                            Text("Everywhere Else (\(choices.usual(kind).name))").tag(Choice?.none)
                            Divider()
                            ForEach(Choice.allCases, id: \.self) { Text($0.name).tag(Choice?.some($0)) }
                        }
                    }
                }
                Section {
                    Button("Remove Destination", role: .destructive) {
                        choices.forget(id)
                        back()
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}
