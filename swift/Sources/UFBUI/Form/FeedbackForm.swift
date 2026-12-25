import SwiftUI
import UFB

/// Delivers a report that the person sent.
public typealias SendFeedback = (Report) async throws -> Delivery

extension View {
    /// Present a feedback form over the app.
    ///
    /// It pictures the app’s window as it opens and suggests that picture, saves the draft in the app’s
    /// own storage, and says when a report was sent.
    ///
    /// - Parameters:
    ///   - fields: What the app says about itself, such as its version. People can see it and leave it out
    ///     under Privacy Controls.
    ///   - suggestsScreenshot: Whether to offer a picture of the app. The person chooses whether to add it.
    ///   - visibility: Who can read reports. A public form says so, and asks before it sends.
    ///   - notice: Your own warning, such as “This creates a public issue.”
    ///   - send: Delivers the report. The app decides where, so the form shows no address. Without it, the
    ///     form saves the report as a file instead.
    public func feedbackForm(
        isPresented: Binding<Bool>, fields: @autoclosure @escaping () -> KeyValuePairs<String, String> = [:],
        suggestsScreenshot: Bool = true, visibility: Site.Visibility? = nil, notice: String? = nil, send: SendFeedback? = nil
    ) -> some View {
        modifier(FormPresenter(isPresented: isPresented, fields: fields, suggestsScreenshot: suggestsScreenshot,
                               options: FormOptions(visibility: visibility, notice: notice, send: send)))
    }
}

/// The feedback form as a view, for an app that presents it with UIKit or AppKit.
/// In SwiftUI, use `feedbackForm(isPresented:)` instead.
///
///     present(UIHostingController(rootView: FeedbackForm(fields: ["version": "2.4"]) { report in
///         try await Connection.direct.send(report, to: destination)
///     }), animated: true)
public struct FeedbackForm: View {
    @StateObject private var model: FormModel
    private let close: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    /// - Parameters:
    ///   - fields: What the app says about itself, such as its version. People can see it and leave it out
    ///     under Privacy Controls.
    ///   - screenshot: A PNG to suggest. Take it before the form covers the app, as with ``screenshot()``.
    ///   - visibility: Who can read reports. A public form says so, and asks before it sends.
    ///   - notice: Your own warning, such as “This creates a public issue.”
    ///   - close: Takes the form away. Leave it out if the form is presented modally.
    ///   - send: Delivers the report. Without it, the form saves the report as a file instead.
    public init(fields: KeyValuePairs<String, String> = [:], screenshot: Data? = nil, visibility: Site.Visibility? = nil,
                notice: String? = nil, close: (() -> Void)? = nil, send: SendFeedback? = nil) {
        _model = StateObject(wrappedValue: FormModel(details: fields, screenshot: screenshot,
                                                     options: FormOptions(visibility: visibility, notice: notice, send: send)))
        self.close = close
    }

    public var body: some View { FormScreen(model: model) { if let close { close() } else { dismiss() } } }

    /// A picture of the app’s front window as a PNG, without anything from other apps.
    @MainActor public static func screenshot() -> Data? { Screenshot.capture() }
}

private struct FormPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let fields: () -> KeyValuePairs<String, String>
    let suggestsScreenshot: Bool
    let options: FormOptions
    @State private var model: FormModel?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, open in
                if !open { model = nil } else if model == nil {
                    // The form isn’t over the app yet.
                    model = FormModel(details: fields(), screenshot: suggestsScreenshot ? Screenshot.capture() : nil, options: options)
                }
            }
            .sheet(item: $model, onDismiss: { isPresented = false }) { model in
                FormScreen(model: model) { self.model = nil }
            }
    }
}

/// Everything that both platforms do while the form is open.
struct FormScreen: View {
    @ObservedObject var model: FormModel
    let close: () -> Void
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let sent = model.sent { SentConfirmation(sent, finish: close) {} } else { FormBody(model: model, close: close) }
        }
        .interactiveDismissDisabled(model.busy)
        .environment(\.fileMarks, model.fileMarks)
        .task(id: model.draft.message) {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            await model.suggestTitle()
        }
        .task(id: FormSnapshot(model.draft)) {
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            await model.save()
        }
        .onChange(of: phase) { if phase != .active { Task { await model.save() } } }
        .onDisappear { Task { await model.save() } }
    }
}

/// What the saved draft depends on. The bytes of a file never change for a given ID.
private struct FormSnapshot: Equatable {
    let id: UUID
    let message: String
    let subject, from: String?
    let files: [UUID]
    let notes: [FileNote]
    let keepsLocation: [UUID: Bool]?
    let includesDetails: Bool

    init(_ draft: FormDraft) {
        id = draft.id
        message = draft.message
        subject = draft.subject?.text
        from = draft.from
        files = draft.files.map(\.id)
        notes = draft.notes
        keepsLocation = draft.keepsLocation
        includesDetails = draft.includesDetails
    }
}

// MARK: Parts

/// A warning that the app gives, or that the report is public.
struct FormNotice: View {
    @ObservedObject var model: FormModel

    var body: some View {
        if let notice = model.notice {
            Label {
                Text(verbatim: notice).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: model.options.visibility == .public ? "globe" : "exclamationmark.circle")
                    .foregroundStyle(.orange).accessibilityHidden(true)
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

/// The picture of the app that the person can add.
struct SuggestedScreenshot: View {
    @ObservedObject var model: FormModel
    let open: (Attachment) -> Void

    var body: some View {
        if model.offersScreenshot, let file = model.screenshot {
            VStack(alignment: .leading, spacing: 8) {
                Text("Suggested").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                SuggestionRow(title: "Screenshot", name: "screenshot", add: model.addScreenshot, dismiss: model.dismissScreenshot) {
                    Button { open(file) } label: {
                        if let image = Thumbnails.image(file) {
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
                        }
                    }
                    .buttonStyle(.plain).accessibilityLabel("Preview screenshot")
                }
            }
            .padding(12)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

/// From and Subject, as they are in UFB’s own apps.
struct FormFields: View {
    @ObservedObject var model: FormModel
    let showsFrom: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsFrom {
                FromLine(sender: Sender(name: model.draft.from), clear: { model.draft.from = nil },
                         rename: { model.draft.from = $0 }) {}.inset()
                line
            }
            FieldRow(label: "Subject") {
                VStack(alignment: .leading, spacing: 4) {
                    FeedbackTitleField(title: $model.draft.subject, prompt: "Optional").fontWeight(.medium).textFieldStyle(.plain)
                }
                if model.draft.subject?.text.isEmpty == false {
                    // An explicitly cleared subject never gets another suggestion.
                    RemoveButton(name: "subject") { model.draft.subject = FeedbackTitle(text: "") }
                        #if os(iOS)
                        .padding(.trailing, -10)
                        #endif
                }
            }.inset()
            line
        }
    }

    private var line: some View {
        #if os(iOS)
        Divider().padding(.leading, DraftSpace.margin)
        #else
        Divider().padding(.horizontal, DraftLayout.margin)
        #endif
    }
}

private extension View {
    /// Rows on the Mac have a margin of their own.
    func inset() -> some View {
        #if os(iOS)
        padding(.horizontal, DraftSpace.margin)
        #else
        self
        #endif
    }
}

/// What the app says about itself, with a way to leave it out.
struct DetailRows: View {
    @ObservedObject var model: FormModel

    var body: some View {
        Toggle("App Details", isOn: $model.draft.includesDetails)
        if model.draft.includesDetails {
            ForEach(Array(model.draft.details.enumerated()), id: \.offset) { _, detail in
                LabeledContent {
                    Text(verbatim: detail.value).textSelection(.enabled)
                } label: { Text(verbatim: detail.name.prefix(1).uppercased() + detail.name.dropFirst()) }
            }
        }
    }
}
