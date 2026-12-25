import SwiftUI

/// Something the draft could include, with the choice beside it.
@_spi(Apps) public struct SuggestionRow<Picture: View>: View {
    let title: String
    /// Where it comes from, as a tip.
    let detail: LocalizedStringKey
    /// What the buttons call it, such as “screenshot”.
    let name: String
    let add: () -> Void
    let dismiss: () -> Void
    @ViewBuilder let picture: Picture

    public init(title: String, detail: LocalizedStringKey = "", name: String, add: @escaping () -> Void, dismiss: @escaping () -> Void,
                @ViewBuilder picture: () -> Picture) {
        self.title = title
        self.detail = detail
        self.name = name
        self.add = add
        self.dismiss = dismiss
        self.picture = picture()
    }

    public var body: some View {
        HStack(spacing: 10) {
            picture.frame(width: 64, height: 40)
            Text(verbatim: title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                .help(detail)
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                Button("Add \(name)", systemImage: "plus", action: add).help("Add \(name)").touchable()
                Button("Dismiss \(name)", systemImage: "xmark", action: dismiss).help("Dismiss \(name)").touchable()
            }
            #if os(macOS)
            .quietIcon()
            #else
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).fontWeight(.medium)
            #endif
        }
    }
}

private extension View {
    /// Large enough for a finger.
    func touchable() -> some View {
        #if os(iOS)
        frame(width: 44, height: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }
}
