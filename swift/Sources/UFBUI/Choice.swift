import Foundation

/// Whether UFB adds something, as Safari’s settings for a website.
@_spi(Apps) public enum Choice: String, Codable, CaseIterable, Sendable {
    case always, ask, never

    public var name: String {
        switch self {
        case .always: "Always"
        case .ask: "Ask"
        case .never: "Never"
        }
    }
}

/// What a rule is about.
@_spi(Apps) public enum RuleKind: String, CaseIterable, Sendable {
    case app, location

    #if os(iOS)
    // A report from iPhone or iPad never says which app it is about.
    public static let allCases: [RuleKind] = [.location]
    #endif

    public var name: String {
        switch self {
        case .app: "App Details"
        case .location: "Photo Locations"
        }
    }

    public var symbol: String {
        switch self {
        case .app: "macwindow"
        case .location: "location"
        }
    }
}
