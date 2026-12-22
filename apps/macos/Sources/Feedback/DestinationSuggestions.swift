import SwiftUI

/// Somewhere to send a draft. Choosing it is the same as typing its title.
struct DestinationSuggestion: Equatable {
    let title: String
    let icon: String
    var chosen = false

    /// Matches from the start come first. Nothing is left to suggest once the text is the only match.
    static func matching(_ text: String, in all: [DestinationSuggestion]) -> [DestinationSuggestion] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return all }
        let found = all.filter { $0.title.localizedStandardContains(words) }
        if found.count == 1, found[0].title.caseInsensitiveCompare(words) == .orderedSame { return [] }
        func starts(_ suggestion: DestinationSuggestion) -> Bool {
            suggestion.title.range(of: words, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }
        return found.filter(starts) + found.filter { !starts($0) }
    }
}

struct DestinationSuggestions: View {
    let suggestions: [DestinationSuggestion]
    var highlighted: Int?
    let choose: (DestinationSuggestion) -> Void

    #if os(macOS)
    private let height: CGFloat = 28
    private static let selection = Color(nsColor: .selectedContentBackgroundColor)
    private static let selectedText = Color(nsColor: .alternateSelectedControlTextColor)
    #else
    private let height: CGFloat = 44
    private static let selection = Color.accentColor
    private static let selectedText = Color.white
    #endif
    @State private var hovered: Int?

    private func fill(_ index: Int) -> Color {
        index == highlighted ? Self.selection : .primary.opacity(index == hovered ? 0.08 : 0)
    }

    var body: some View {
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(suggestions.enumerated()), id: \.element.title) { index, suggestion in
                    Button { choose(suggestion) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: suggestion.icon).frame(width: 20)
                                .foregroundStyle(index == highlighted ? .primary : .secondary)
                                .accessibilityHidden(true)
                            Text(verbatim: suggestion.title).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 12)
                            if suggestion.chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                        .foregroundStyle(index == highlighted ? Self.selectedText : .primary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: height)
                        .background(fill(index), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // The pointer may just be resting here, so it never changes what Return picks.
                    .onHover { hovered = $0 ? index : hovered == index ? nil : hovered }
                    .accessibilityAddTraits(suggestion.chosen ? .isSelected : [])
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
}
