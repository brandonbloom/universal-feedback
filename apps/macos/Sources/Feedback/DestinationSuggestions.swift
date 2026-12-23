import SwiftUI
import UFB

/// The kind of address recognized in To, independent of delivery availability.
enum DestinationIcon: String {
    case github, email, website, local, household, other

    var symbol: String {
        switch self {
        case .github: "dot.circle"
        case .email: "envelope"
        case .website: "globe"
        case .local: "desktopcomputer"
        case .household: "house"
        case .other: "arrow.up.right.square"
        }
    }

    var name: String {
        switch self {
        case .github: DestinationPlugin.github.name
        case .email: DestinationPlugin.email.name
        case .website: DestinationPlugin.website.name
        case .local: "Local receiver"
        case .household: "Household"
        case .other: "Other destination"
        }
    }
}

/// Somewhere to send a draft. A plugin can supply an address distinct from its label.
struct DestinationSuggestion: Equatable {
    let title: String
    let icon: String
    var chosen = false
    var address: String?

    /// The best matches first. What is already typed in full isn’t a suggestion.
    static func matching(_ text: String, in all: [DestinationSuggestion]) -> [DestinationSuggestion] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return all }
        let matches = all.filter {
            $0.title.localizedStandardContains(words) && $0.title.caseInsensitiveCompare(words) != .orderedSame
        }
        return matches.filter { $0.rest(after: words) != nil } + matches.filter { $0.rest(after: words) == nil }
    }

    /// The letters left to type, if the title starts with this text.
    func rest(after text: String) -> String? {
        guard let start = title.range(of: text, options: [.anchored, .caseInsensitive]) else { return nil }
        return String(title[start.upperBound...])
    }
}

struct DestinationSuggestions: View {
    let suggestions: [DestinationSuggestion]
    var highlighted: Int?
    let choose: (DestinationSuggestion) -> Void

    var body: some View {
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(suggestions.enumerated()), id: \.offset) { index, suggestion in
                    Row(suggestion: suggestion, highlighted: index == highlighted) { choose(suggestion) }
                }
            }
            .padding(5)
            .frame(maxWidth: 340)
            .background {
                RoundedRectangle(cornerRadius: 10).fill(.background).shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15)) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Suggested destinations")
        }
    }

    private struct Row: View {
        let suggestion: DestinationSuggestion
        let highlighted: Bool
        let choose: () -> Void
        @State private var hovering = false

        #if os(macOS)
        private let height: CGFloat = 28
        private static let selection = Color(nsColor: .selectedContentBackgroundColor)
        private static let selectedText = Color(nsColor: .alternateSelectedControlTextColor)
        #else
        private let height: CGFloat = 44
        private static let selection = Color.accentColor
        private static let selectedText = Color.white
        #endif

        var body: some View {
            Button(action: choose) {
                HStack(spacing: 8) {
                    Image(systemName: suggestion.icon).frame(width: 20)
                        .foregroundStyle(highlighted ? .primary : .secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: suggestion.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    if suggestion.chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
                .foregroundStyle(highlighted ? Self.selectedText : .primary)
                .padding(.horizontal, 8)
                .frame(minHeight: height)
                .background(highlighted ? Self.selection : .primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The pointer may just be resting here, so it never changes what Return picks.
            .onHover { hovering = $0 }
            .accessibilityAddTraits(suggestion.chosen ? .isSelected : [])
        }
    }
}
