import SwiftUI
import UFB

extension DestinationPlugin {
    var icon: DestinationIcon { DestinationIcon(rawValue: id) ?? .other }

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

struct DestinationSettings: View {
    let plugins: [DestinationPlugin]

    var body: some View {
        Form {
            SignatureSettings()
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
            } header: {
                Text("Destination plugins")
            } footer: {
                Text("Expand a plugin to see the addresses it recognizes in To. GitHub issues can’t be sent from this app yet.")
                    .frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 510)
    }
}

#if DEBUG
#Preview("Destination settings") { DestinationSettings(plugins: DestinationPlugin.macPlugins) }
#endif
