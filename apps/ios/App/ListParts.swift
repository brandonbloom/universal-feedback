import SwiftUI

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
