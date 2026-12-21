import SwiftUI

struct ReportReference: View {
    let id: UUID

    var short: String { String(id.uuidString.prefix(8)).lowercased() }

    var body: some View {
        DisclosureGroup {
            Text(verbatim: id.uuidString.lowercased())
                .font(.callout.monospaced())
                .textSelection(.enabled)
        } label: {
            HStack {
                Text("Reference")
                Text(verbatim: short).monospaced()
            }
        }
        .accessibilityHint("Show or hide the full report ID")
    }
}
