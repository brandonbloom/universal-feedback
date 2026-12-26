import SwiftUI
import UFB
@_spi(Apps) import UFBUI

enum SettingsPane: Hashable {
    case signature, destinations, rule(RuleKind), providers

    var name: String {
        switch self {
        case .signature: "Signature"
        case .destinations: "Destinations"
        case .rule(let kind): kind.name
        case .providers: "Providers"
        }
    }

    var symbol: String {
        switch self {
        case .signature: "pencil.line"
        case .destinations: "tray.full"
        case .rule(let kind): kind.symbol
        case .providers: "puzzlepiece.extension"
        }
    }

    /// Other words that people may search for.
    private var words: String {
        switch self {
        case .signature: "email footer name"
        case .destinations: "address book recipients people trust"
        case .rule(.app): "version always ask never"
        case .rule(.location): "gps map pictures privacy always ask never"
        case .providers: "github account sign in gh email website local plugins addresses"
        }
    }

    func matches(_ search: String) -> Bool {
        let search = search.trimmingCharacters(in: .whitespaces)
        return search.isEmpty || (name + " " + words).localizedStandardContains(search)
    }
}

/// Settings with a sidebar, as in System Settings.
struct SettingsView: View {
    @ObservedObject var choices: Choices
    let github: GitHubAccount
    let plugins: [DestinationPlugin]
    @State var pane: SettingsPane? = .signature
    /// The open destination.
    @State var shown: String?
    @State private var search = ""

    private var findsDestination: Bool {
        let words = search.trimmingCharacters(in: .whitespaces)
        return !words.isEmpty && choices.destinations.contains { $0.name.localizedStandardContains(words) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { pane }, set: { pane = $0 ?? pane; shown = nil })) {
                section(nil, [.signature, .destinations])
                section("Rules", RuleKind.allCases.map(SettingsPane.rule))
                section("Other", [.providers])
            }
            .searchable(text: $search, placement: .sidebar)
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 280)
        } detail: {
            if pane == .destinations, let shown {
                DestinationPage(choices: choices, id: shown) { self.shown = nil }
            } else { detail }
        }
        .navigationTitle(pane?.name ?? "Settings")
        .frame(minWidth: 620, minHeight: 400)
    }

    @ViewBuilder private func section(_ title: String?, _ panes: [SettingsPane]) -> some View {
        let shown = panes.filter { $0.matches(search) || $0 == .destinations && findsDestination }
        if !shown.isEmpty {
            Section {
                ForEach(shown, id: \.self) { Label($0.name, systemImage: $0.symbol).tag($0) }
            } header: { if let title { Text(title) } }
        }
    }

    @ViewBuilder private var detail: some View {
        switch pane ?? .signature {
        case .signature: SignatureSettings()
        case .destinations: DestinationList(choices: choices, filter: findsDestination ? search : "") { shown = $0 }
        case .rule(let kind): RuleSettings(choices: choices, kind: kind)
        case .providers: ProviderSettings(plugins: plugins) { GitHubAccountSection(github: github) }
        }
    }
}

#if DEBUG
extension Choices {
    /// Made-up destinations for previews and samples.
    static var sample: Choices {
        let choices = Choices(), day: TimeInterval = 86_400
        let places = ["support@shop.example", "sam@example.org", "alex@example.org", "beta@maps.example", "help@reader.example"]
        for (index, address) in places.enumerated().reversed() {
            choices.record(KnownDestination.id(email: address), name: address, at: Date(timeIntervalSince1970: 1_798_000_000 - Double(index * index) * 3 * day))
        }
        choices.record("http://127.0.0.1:50124", name: "127.0.0.1:50124", at: Date(timeIntervalSince1970: 1_797_600_000))
        choices.setTrust(true, for: "http://127.0.0.1:50124", name: "127.0.0.1:50124")
        choices.setRule(.never, .app, for: KnownDestination.id(email: places[0]), name: places[0])
        choices.setRule(.always, .location, for: KnownDestination.id(email: places[3]), name: places[3])
        return choices
    }
}

#Preview("Settings signature") { SettingsView(choices: .sample, github: .sample, plugins: DestinationPlugin.macPlugins).frame(width: 780, height: 540) }
#Preview("Settings destinations") {
    SettingsView(choices: .sample, github: .sample, plugins: DestinationPlugin.macPlugins, pane: .destinations).frame(width: 780, height: 540)
}
#Preview("Settings destination") {
    SettingsView(choices: .sample, github: .sample, plugins: DestinationPlugin.macPlugins, pane: .destinations, shown: "mailto:support@shop.example")
        .frame(width: 780, height: 540)
}
#Preview("Settings rule") {
    SettingsView(choices: .sample, github: .sample, plugins: DestinationPlugin.macPlugins, pane: .rule(.app)).frame(width: 780, height: 540)
}
#Preview("Settings providers") {
    SettingsView(choices: .sample, github: .sample, plugins: DestinationPlugin.macPlugins, pane: .providers).frame(width: 780, height: 540)
}
#endif
