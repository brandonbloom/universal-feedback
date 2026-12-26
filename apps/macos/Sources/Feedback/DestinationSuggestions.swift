import SwiftUI
import UFB
@_spi(Apps) import UFBUI

/// The kind of address recognized in To, independent of delivery availability.
enum DestinationIcon: String {
    case github, email, website, local, household, other

    /// GitHub and sites that take UFB reports have marks instead. A globe would say that anyone can read them. See ``DestinationGlyph``.
    fileprivate var symbol: String? {
        switch self {
        case .github, .website: nil
        case .email: "envelope"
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

/// The picture for a kind of destination, at the size of the text around it.
struct DestinationGlyph: View {
    let icon: DestinationIcon
    @ScaledMetric(relativeTo: .body) private var size = 14.0

    init(_ icon: DestinationIcon) { self.icon = icon }

    var body: some View {
        if let symbol = icon.symbol {
            Image(systemName: symbol)
        } else if icon == .website {
            PlugMark().fill(style: FillStyle(eoFill: true)).frame(width: size, height: size + 1).accessibilityElement()
        } else {
            GitHubMark().frame(width: size, height: size).accessibilityElement()
        }
    }
}

/// The UFB plug from docs/brand/icon.svg. Fill it with the even-odd rule, so the contacts and text stay open.
private struct PlugMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: 81, y: 17, width: 78, height: 49), cornerSize: CGSize(width: 4, height: 4))
        path.addRect(CGRect(x: 95.84, y: 34.5, width: 14, height: 14))
        path.addRect(CGRect(x: 130.16, y: 34.5, width: 14, height: 14))
        path.move(to: CGPoint(x: 61, y: 74))
        path.addLine(to: CGPoint(x: 179, y: 74))
        path.addQuadCurve(to: CGPoint(x: 181, y: 76), control: CGPoint(x: 181, y: 74))
        path.addLine(to: CGPoint(x: 181, y: 174))
        path.addQuadCurve(to: CGPoint(x: 159, y: 196), control: CGPoint(x: 181, y: 196))
        path.addLine(to: CGPoint(x: 126, y: 196))
        path.addLine(to: CGPoint(x: 88, y: 229))
        path.addLine(to: CGPoint(x: 88, y: 196))
        path.addLine(to: CGPoint(x: 81, y: 196))
        path.addQuadCurve(to: CGPoint(x: 59, y: 174), control: CGPoint(x: 59, y: 196))
        path.addLine(to: CGPoint(x: 59, y: 76))
        path.addQuadCurve(to: CGPoint(x: 61, y: 74), control: CGPoint(x: 59, y: 74))
        path.closeSubpath()
        path.addRect(CGRect(x: 86.5, y: 115.5, width: 67, height: 12))
        path.addRect(CGRect(x: 86.5, y: 142.5, width: 43, height: 12))
        let scale = min(rect.width / 122, rect.height / 212)
        return path.applying(CGAffineTransform(translationX: rect.midX - 120 * scale, y: rect.midY - 123 * scale).scaledBy(x: scale, y: scale))
    }
}

/// GitHub’s mark, from its MIT-licensed Octicons, on a 16 point square.
private struct GitHubMark: Shape {
    private static let start = CGPoint(x: 6.77, y: 11.33)
    /// Two control points and an end for each curve, or just the end of a line.
    private static let segments: [[Double]] = [
        [4.7, 11.08, 3.25, 9.59, 3.25, 7.67], [3.25, 6.89, 3.53, 6.05, 4, 5.48], [3.8, 4.97, 3.83, 3.87, 4.06, 3.42],
        [4.69, 3.34, 5.53, 3.67, 6.03, 4.12], [6.62, 3.94, 7.25, 3.84, 8.02, 3.84], [8.78, 3.84, 9.41, 3.94, 9.97, 4.11],
        [10.45, 3.67, 11.31, 3.34, 11.94, 3.42], [12.16, 3.84, 12.19, 4.94, 11.98, 5.47], [12.48, 6.06, 12.75, 6.86, 12.75, 7.67],
        [12.75, 9.59, 11.3, 11.05, 9.2, 11.31], [9.73, 11.66, 10.09, 12.41, 10.09, 13.27], [10.09, 14.89],
        [10.09, 15.36, 10.48, 15.62, 10.95, 15.44], [13.78, 14.36, 16, 11.53, 16, 8.03], [16, 3.61, 12.41, 0, 7.98, 0],
        [3.56, 0, 0, 3.61, 0, 8.03], [0, 9.65, 0.49, 11.23, 1.41, 12.56], [2.34, 13.89, 3.65, 14.9, 5.17, 15.45],
        [5.59, 15.61, 6, 15.33, 6, 14.91], [6, 13.66], [5.78, 13.75, 5.5, 13.81, 5.25, 13.81],
        [4.22, 13.81, 3.61, 13.25, 3.17, 12.2], [3, 11.78, 2.81, 11.53, 2.45, 11.48], [2.27, 11.47, 2.2, 11.39, 2.2, 11.3],
        [2.2, 11.11, 2.52, 10.97, 2.83, 10.97], [3.28, 10.97, 3.67, 11.25, 4.08, 11.83], [4.39, 12.28, 4.72, 12.48, 5.11, 12.48],
        [5.5, 12.48, 5.75, 12.34, 6.11, 11.98], [6.38, 11.72, 6.58, 11.48, 6.77, 11.33],
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: Self.start)
        for segment in Self.segments {
            let points = stride(from: 0, to: segment.count, by: 2).map { CGPoint(x: segment[$0], y: segment[$0 + 1]) }
            if points.count == 3 {
                path.addCurve(to: points[2], control1: points[0], control2: points[1])
            } else {
                path.addLine(to: points[0])
            }
        }
        path.closeSubpath()
        let scale = min(rect.width, rect.height) / 16
        return path.applying(CGAffineTransform(translationX: rect.midX - 8 * scale, y: rect.midY - 8 * scale).scaledBy(x: scale, y: scale))
    }
}

/// Somewhere to send a draft. A plugin can supply an address distinct from its label.
struct DestinationSuggestion: Equatable {
    let title: String
    let icon: DestinationIcon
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
                    DestinationGlyph(suggestion.icon).frame(width: 20)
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
