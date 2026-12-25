import SwiftUI
import UFB

/// Where a report about a security problem goes. Marking a report never sends it.
enum SecurityRoute: Equatable, Sendable {
    /// The person chose this place, so it always wins.
    case chosen(String)
    case contact(SecurityContact)
    /// The site’s usual destination is private.
    case usual
    case none

    /// Ask the site. Only its own origin is contacted.
    static func find(_ page: String, using connection: Connection = .direct) async throws -> SecurityRoute {
        let site = try? await Site.find(page, using: connection)
        if let contact = try await SecurityContact.find(page, site: site, using: connection) { return .contact(contact) }
        return site?.visibility == .private ? .usual : .none
    }

    /// The address for an ordinary email, if that is how to reach the contact.
    var email: String? {
        guard case .contact(let contact) = self, case .email(let address) = contact.way else { return nil }
        return EmailMessage.address(address)
    }

    var page: URL? {
        guard case .contact(let contact) = self, case .page(let page) = contact.way else { return nil }
        return page
    }

    /// Whether the app can send the report there itself.
    var sends: Bool {
        switch self {
        case .chosen, .usual: true
        case .contact: email != nil
        case .none: false
        }
    }

    var message: String {
        switch self {
        case .chosen(let place): return "Marked as a security problem. It goes only to \(place)."
        case .usual: return "No security contact was found. This goes to the usual private address."
        case .none:
            return "No private contact was found. Type an email address you trust, or save a copy. You could also " +
                "send a short note that asks for a private contact, without the details."
        case .contact(let contact):
            let from = contact.source == .gitHub ? "from GitHub" : "from the site’s \(contact.source.rawValue)"
            let late = contact.expired ? " That file has expired, so the contact may be out of date." : ""
            return switch contact.way {
            case .email(let address): "This goes to \(address), \(from).\(late)"
            case .page: "Security problems go through a web page, \(from). Open it and paste your message.\(late)"
            case .phone(let number): "The only security contact is a phone number: \(number).\(late)"
            }
        }
    }
}

/// Says where a security report goes, above the message.
struct SecurityPanel: View {
    /// Nil until the person names a site or an address.
    let route: SecurityRoute?
    let searching: Bool
    let copy: () -> Void
    let undo: () -> Void
    @State private var copied = false

    private var contact: SecurityContact? {
        guard case .contact(let contact) = route else { return nil }
        return contact
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(verbatim: searching ? "Looking for a private contact…" : route?.message ??
                    "Type an email address you trust. Or type a website, and the app looks for its private contact.")
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } icon: { Image(systemName: "exclamationmark.shield").accessibilityHidden(true) }
            if route?.email != nil, contact?.encryption != nil {
                Text("They offer a key for encrypted email. UFB doesn’t encrypt, so use another tool if that matters.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { choices }
                VStack(alignment: .leading, spacing: 8) { choices }
            }
            .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Security problem")
        .onChange(of: route) { copied = false }
    }

    @ViewBuilder private var choices: some View {
        if let page = route?.page {
            Button(copied ? "Copied" : "Copy Message") {
                copy()
                copied = true
            }
            Link("Open \(page.host ?? "Page")", destination: page)
        }
        if let policy = contact?.policy { Link("Their Policy", destination: policy) }
        if let key = contact?.encryption { Link("Their Encryption Key", destination: key) }
        Button("Not a Security Problem", action: undo)
    }
}
