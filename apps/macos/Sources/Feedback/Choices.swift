import SwiftUI

/// Whether UFB adds something, as Safari’s settings for a website.
enum Choice: String, Codable, CaseIterable, Sendable {
    case always, ask, never

    var name: String {
        switch self {
        case .always: "Always"
        case .ask: "Ask"
        case .never: "Never"
        }
    }
}

/// What a rule is about.
enum RuleKind: String, CaseIterable, Sendable {
    case app, location

    #if os(iOS)
    // A report from iPhone or iPad never says which app it is about.
    static let allCases: [RuleKind] = [.location]
    #endif

    var name: String {
        switch self {
        case .app: "App Details"
        case .location: "Photo Locations"
        }
    }

    var symbol: String {
        switch self {
        case .app: "macwindow"
        case .location: "location"
        }
    }

    /// The rule until the person sets one.
    fileprivate var original: Choice { self == .app ? .always : .never }
}

/// A place the person has sent feedback to, and what they decided about it.
struct KnownDestination: Codable, Equatable, Identifiable {
    /// The address as a URL, so an email address and a receiver can’t be mistaken for each other.
    let id: String
    var name: String
    var last: Date?
    var count = 0
    var trusted = false
    /// Raw values as keys, so the saved form is an ordinary object.
    private var rules: [String: Choice] = [:]

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    var icon: DestinationIcon {
        if id.hasPrefix("mailto:") { return .email }
        #if os(iOS)
        if Household.matches(URL(string: id)) { return .household }
        #endif
        return id.hasPrefix("https://") ? .website : .local
    }

    /// What someone would type in To.
    var address: String {
        if icon == .email { return name }
        let site = id.prefix { $0 != "?" && $0 != "#" }
        return String(site.trimmingPrefix("https://").trimmingPrefix("http://"))
    }

    subscript(kind: RuleKind) -> Choice? {
        get { rules[kind.rawValue] }
        set { rules[kind.rawValue] = newValue }
    }

    static func id(email: String) -> String { "mailto:" + email.lowercased() }
}

/// Destinations and rules, kept on this device.
@MainActor
final class Choices: ObservableObject {
    private struct Saved: Codable {
        var destinations: [KnownDestination] = []
        var usual: [String: Choice] = [:]
    }

    static let key = "sendChoices"
    @Published private var saved: Saved { didSet { persist() } }
    private let defaults: UserDefaults?

    /// - Parameter defaults: Nil keeps everything in memory, for tests and previews.
    init(_ defaults: UserDefaults? = nil) {
        self.defaults = defaults
        saved = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    /// Whether this device has nothing from an earlier launch.
    var isNew: Bool { defaults?.object(forKey: Self.key) == nil }

    private func persist() {
        guard let defaults, let data = try? JSONEncoder().encode(saved) else { return }
        defaults.set(data, forKey: Self.key)
    }

    /// The latest first.
    var destinations: [KnownDestination] {
        saved.destinations.sorted { ($0.last ?? .distantPast) > ($1.last ?? .distantPast) }
    }

    subscript(id: String) -> KnownDestination? { saved.destinations.first { $0.id == id } }

    private func change(_ id: String, name: String, _ edit: (inout KnownDestination) -> Void) {
        if let index = saved.destinations.firstIndex(where: { $0.id == id }) {
            edit(&saved.destinations[index])
        } else {
            var place = KnownDestination(id: id, name: name)
            edit(&place)
            saved.destinations.append(place)
        }
    }

    func record(_ id: String, name: String, at date: Date = Date()) {
        change(id, name: name) {
            $0.name = name
            $0.last = max(date, $0.last ?? date)
            $0.count += 1
        }
    }

    func forget(_ id: String) { saved.destinations.removeAll { $0.id == id } }

    func usual(_ kind: RuleKind) -> Choice { saved.usual[kind.rawValue] ?? kind.original }
    func setUsual(_ choice: Choice, for kind: RuleKind) { saved.usual[kind.rawValue] = choice }

    func rule(_ kind: RuleKind, for id: String?) -> Choice {
        id.flatMap { self[$0]?[kind] } ?? usual(kind)
    }

    /// - Parameter choice: Nil goes back to the rule for everywhere else.
    func setRule(_ choice: Choice?, _ kind: RuleKind, for id: String, name: String) {
        change(id, name: name) { $0[kind] = choice }
    }

    func trusts(_ id: String?) -> Bool { id.flatMap { self[$0]?.trusted } ?? false }
    func setTrust(_ trusted: Bool, for id: String, name: String) {
        change(id, name: name) { $0.trusted = trusted }
    }
}
