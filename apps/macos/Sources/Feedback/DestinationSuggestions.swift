import SwiftUI

/// Somewhere to send a draft. Choosing it is the same as typing its title.
struct DestinationSuggestion: Equatable {
    let title: String
    let icon: String
    var chosen = false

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
                ForEach(Array(suggestions.enumerated()), id: \.element.title) { index, suggestion in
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
        #else
        private let height: CGFloat = 44
        #endif

        var body: some View {
            Button(action: choose) {
                HStack(spacing: 8) {
                    Image(systemName: suggestion.icon).frame(width: 20).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: suggestion.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    if suggestion.chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                }
                .padding(.horizontal, 8)
                .frame(minHeight: height)
                .background(.primary.opacity(highlighted ? 0.12 : hovering ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(suggestion.chosen ? .isSelected : [])
        }
    }
}
