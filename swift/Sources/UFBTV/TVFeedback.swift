#if os(tvOS)
import SwiftUI
import UFB

/// Delivers a report that the person sent.
public typealias Sender = (Report) async throws -> Delivery

extension View {
    /// Present a feedback screen that works with a remote, an iPhone's keyboard or dictation.
    ///
    /// Put it on the app's outermost view. It pictures the app when it opens, keeps the draft when
    /// it closes, and says over the app that a report was sent.
    ///
    /// - Parameters:
    ///   - fields: Details to send along, such as app and version. The screen lists them under Details.
    ///   - includesScreenshot: Whether a new draft starts with the picture included. The person can
    ///     remove it. Turn it off if the app shows private things, and the picture is only suggested.
    ///   - send: Delivers the report. The app decides where, so the screen shows no address.
    public func tvFeedback(
        isPresented: Binding<Bool>, fields: @autoclosure @escaping () -> KeyValuePairs<String, String> = [:],
        includesScreenshot: Bool = true, send: @escaping Sender
    ) -> some View {
        modifier(TVFeedback(isPresented: isPresented, fields: fields, includesScreenshot: includesScreenshot, send: send))
    }
}

private struct TVFeedback: ViewModifier {
    @Binding var isPresented: Bool
    let fields: () -> KeyValuePairs<String, String>
    let includesScreenshot: Bool
    let send: Sender

    @StateObject private var model = FeedbackModel()

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { if $0 { open() } }
            .onAppear { if isPresented { open() } }
            .fullScreenCover(isPresented: $model.isOpen, onDismiss: { isPresented = false }) {
                FeedbackScreen(model: model, send: send)
            }
            .overlay(alignment: .top) {
                if let sent = model.sent {
                    Text(sent)
                        .padding(.horizontal, 40)
                        .padding(.vertical, 20)
                        .background(.regularMaterial, in: Capsule())
                        .transition(.opacity)
                }
            }
            .animation(.default, value: model.sent)
    }

    private func open() {
        if model.draft == nil {
            model.draft = Draft(fields: fields(), screenshot: Screenshot.capture(), includesScreenshot: includesScreenshot)
        }
        model.isOpen = true
    }
}

@MainActor
final class FeedbackModel: ObservableObject {
    @Published var isOpen = false {
        didSet { if !isOpen, !isSending, draft?.isWorthKeeping == false { draft = nil } }
    }
    @Published var draft: Draft? {
        didSet { problem = nil; canRetry = false }
    }
    @Published private(set) var isSending = false
    @Published private(set) var problem: String?
    @Published private(set) var canRetry = false
    @Published private(set) var sent: String?

    func submit(_ send: @escaping Sender) {
        guard !isSending, draft?.isReady == true else { return }
        do {
            guard let report = try draft?.report() else { return }
            isSending = true
            Task {
                do {
                    let delivery = try await send(report)
                    isSending = false
                    guard delivery.missing.isEmpty else { return fail("Couldn’t send", canRetry: true) }
                    draft = nil
                    isOpen = false
                    let ref = delivery.ref ?? "Feedback"
                    await confirm("\(ref.hasPrefix("#") ? "Feedback " : "")\(ref) sent")
                } catch let error as InvalidReport {
                    isSending = false
                    fail(error.localizedDescription, canRetry: false)
                } catch {
                    isSending = false
                    fail("Couldn’t send", canRetry: true)
                }
            }
        } catch {
            fail(error.localizedDescription, canRetry: false)
        }
    }

    private func fail(_ text: String, canRetry: Bool) {
        problem = text
        self.canRetry = canRetry
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func confirm(_ text: String) async {
        sent = text
        UIAccessibility.post(notification: .announcement, argument: text)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        if sent == text { sent = nil }
    }
}
#endif
