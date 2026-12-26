import SwiftUI
import UFB
@_spi(Apps) import UFBUI

extension DestinationPlugin {
    var icon: DestinationIcon { DestinationIcon(rawValue: id) ?? .other }
}

/// The kinds of place that To recognizes.
struct ProviderSettings<Accounts: View>: View {
    let plugins: [DestinationPlugin]
    @ViewBuilder var accounts: Accounts

    var body: some View {
        Form {
            accounts
            Section {
                ForEach(plugins, id: \.id) { plugin in
                    DisclosureGroup {
                        ForEach(plugin.patterns, id: \.self) { pattern in
                            Text(verbatim: pattern).monospaced().textSelection(.enabled)
                        }
                    } label: {
                        Label { Text(verbatim: plugin.name) } icon: { DestinationGlyph(plugin.icon) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// One rule, for each place that has its own and for everywhere else.
struct RuleSettings: View {
    @ObservedObject var choices: Choices
    let kind: RuleKind

    var body: some View {
        let own = choices.destinations.filter { $0[kind] != nil }
        let others = choices.destinations.filter { $0[kind] == nil }
        Form {
            Section {
                ForEach(own) { place in
                    HStack {
                        picker(Binding(get: { place[kind] ?? choices.usual(kind) },
                                       set: { choices.setRule($0, kind, for: place.id, name: place.name) })) {
                            Label { Text(verbatim: place.name).lineLimit(1).truncationMode(.middle) } icon: { DestinationGlyph(place.icon) }
                        }
                        RemoveButton(name: "the rule for \(place.name)") {
                            choices.setRule(nil, kind, for: place.id, name: place.name)
                        }
                    }
                }
                picker(Binding(get: { choices.usual(kind) }, set: { choices.setUsual($0, for: kind) })) { Text("Everywhere Else") }
            }
            if !others.isEmpty {
                Section {
                    Menu("Add Destination") {
                        ForEach(others) { place in
                            Button { choices.setRule(choices.usual(kind), kind, for: place.id, name: place.name) } label: { Text(verbatim: place.name) }
                        }
                    }
                    .fixedSize()
                }
            }
        }
        .formStyle(.grouped)
    }

    private func picker<Name: View>(_ choice: Binding<Choice>, @ViewBuilder name: () -> Name) -> some View {
        Picker(selection: choice) {
            ForEach(Choice.allCases, id: \.self) { Text($0.name).tag($0) }
        } label: { name() }
    }
}
