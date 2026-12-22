import SwiftUI

/// Somewhere to send a draft. Choosing it is the same as typing its title.
struct DestinationSuggestion: Equatable {
    let title: String
    let icon: String
    var chosen = false

    static func matching(_ text: String, in all: [DestinationSuggestion]) -> [DestinationSuggestion] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? all : all.filter { $0.title.localizedStandardContains(words) }
    }
}

struct DestinationSuggestions: View {
    let suggestions: [DestinationSuggestion]
    var highlighted: Int?
    let choose: (DestinationSuggestion) -> Void

    #if os(macOS)
    private let height: CGFloat = 28
    #else
    private let height: CGFloat = 44
    #endif

    var body: some View {
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(suggestions.enumerated()), id: \.element.title) { index, suggestion in
                    Button { choose(suggestion) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: suggestion.icon).frame(width: 20).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text(verbatim: suggestion.title).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 12)
                            if suggestion.chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                        .padding(.horizontal, 8)
                        .frame(minHeight: height)
                        .background(.primary.opacity(index == highlighted ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
