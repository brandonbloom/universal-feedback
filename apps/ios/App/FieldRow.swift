import SwiftUI

/// The space around and inside a draft.
enum DraftSpace {
    static let margin = 18.0
    static let row = 48.0
    static let label = 64.0
}

/// A labeled line above the message, such as To. The labels share one column.
struct FieldRow<Content: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder let content: Content
    @ScaledMetric(relativeTo: .body) private var column = DraftSpace.label
    @Environment(\.dynamicTypeSize) private var typeSize

    init(label: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(label).foregroundStyle(.secondary).lineLimit(1)
                .frame(width: stacked ? nil : column, alignment: .leading)
                .accessibilityHidden(true)
            HStack(spacing: 8) { content }.frame(maxWidth: .infinity, minHeight: DraftSpace.row, alignment: .leading)
        }
    }
}

/// Lines up a note with what is above it, past the label.
private struct FieldNote: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var column = DraftSpace.label
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.padding(.leading, typeSize.isAccessibilitySize ? 0 : column + 8)
    }
}

extension View {
    func fieldNote() -> some View { modifier(FieldNote()) }
}

/// Where a report goes, as one thing to tap.
struct DestinationToken: View {
    let name: String
    let icon: DestinationIcon
    var failed = false

    var body: some View {
        HStack(spacing: 6) {
            DestinationGlyph(icon).imageScale(.small).foregroundStyle(failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            Text(verbatim: name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(failed ? Color.red : .primary)
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(failed ? Color.red.opacity(0.12) : .primary.opacity(0.07), in: Capsule())
        .contentShape(Capsule())
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) { configuration.icon.imageScale(.small); configuration.title }
    }
}

/// Something that went wrong, beside the button that fixes it.
struct Problem: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
        }
        .font(.callout)
    }
}

/// The bar of buttons below a draft. It floats where the system’s own bars do.
struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.padding(.horizontal, 6).glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.padding(.horizontal, 6).background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(0.08)) }
        }
    }
}

extension Date {
    /// The time for today, and the day for anything older.
    var brief: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(self) { return String(localized: "Yesterday") }
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return formatted(calendar.isDate(self, equalTo: Date(), toGranularity: .year) ? day : day.year())
    }
}
