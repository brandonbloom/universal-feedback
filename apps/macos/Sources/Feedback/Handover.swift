import Foundation
import UFB
@_spi(Apps) import UFBUI

/// How a destination plugin delivers a report that another app or page takes over.
///
/// The person finishes it there, so UFB never learns whether it arrived. A plugin without one is
/// for places that this app sends to itself, or can’t send to.
enum Handover: String, Sendable {
    // Raw values are the plugins’ IDs.
    case email, github

    var action: String {
        switch self {
        case .email: "Open Email"
        case .github: "Open Issue"
        }
    }

    var symbol: String {
        switch self {
        case .email: "envelope.fill"
        case .github: "arrow.up.right.square.fill"
        }
    }

    /// What the receiver learns about the person, whatever they type in From.
    var learns: Sender.Known {
        switch self {
        case .email: .email
        case .github: Sender.Known(name: "Your GitHub account", icon: Sender.account)
        }
    }

    /// Whether the person’s signature goes along.
    var signs: Bool { self == .email }

    /// Whether others than the person in To may read it.
    var isOpen: Bool { self == .github }

    func question(_ name: String) -> String {
        switch self {
        case .email: "Email \(name)?"
        case .github: "Open an issue on \(name)?"
        }
    }

    /// For the list of what the person sent. Unless it is confirmed, only they know whether they finished it.
    func past(_ name: String, confirmed: Bool) -> String {
        switch self {
        case .email: "To \(name)"
        case .github: confirmed ? "Opened an issue on \(name)" : "Opened GitHub’s form for \(name)"
        }
    }
}

extension DestinationPlugin {
    var handover: Handover? { Handover(rawValue: id) }
}

extension DestinationMatch {
    var handover: Handover? { Handover(rawValue: pluginID) }
}

/// GitHub’s page for a new issue, with a report in it. Making one contacts nobody.
struct IssueForm {
    // GitHub refuses a longer address.
    static let longest = 8000

    let link: URL
    /// The text to paste into the issue, if the link can’t hold it.
    let paste: String?

    init?(_ message: EmailMessage) {
        guard let repository = DestinationPlugin.github.matches(message.to).first else { return nil }
        func address(_ body: String?) -> String {
            let body = body.map { "&body=" + EmailMessage.encode($0) } ?? ""
            return "https://github.com/\(repository.name)/issues/new?title=" + EmailMessage.encode(message.subject) + body
        }
        let whole = address(message.body.isEmpty ? nil : message.body)
        paste = whole.utf8.count > Self.longest ? message.body : nil
        guard let link = URL(string: paste == nil ? whole : address(nil)) else { return nil }
        self.link = link
    }
}
