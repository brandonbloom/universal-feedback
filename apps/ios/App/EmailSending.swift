import MessageUI
import SwiftUI

extension Report {
    /// The address when this goes out as an ordinary email.
    var email: String? { EmailMessage.address(destination) }

    /// - Parameter contact: Where the site wants security problems, if that isn’t the address the person typed.
    func emailMessage(signature: String?, contact: String? = nil) throws -> EmailMessage? {
        guard let email = email ?? contact else { return nil }
        return EmailMessage(to: email, draft: self, fields: try written().fields, signature: signature)
    }

    func emailWarning(_ message: EmailMessage) throws -> String? {
        var warnings = [String]()
        if let missing = sendChecks { warnings.append(missing.message) }
        warnings += try message.warnings(for: written())
        return warnings.isEmpty ? nil : (["Email \(message.to)?"] + warnings).joined(separator: "\n\n")
    }

    /// A mail app has it, or the person said it was sent. An email has no receipt.
    mutating func markEmailed(contact: String? = nil) throws {
        guard email != nil || contact != nil, frozen == nil else { throw Issue.endpoint }
        frozen = try sentCopy()
        delivered = true
    }
}

/// Mail’s own compose screen. The person can change anything before sending.
struct MailComposer: UIViewControllerRepresentable {
    enum Outcome { case sent, saved, cancelled, failed }

    static var available: Bool { MFMailComposeViewController.canSendMail() }

    let message: EmailMessage
    let finish: (Outcome) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([message.to])
        mail.setSubject(message.subject)
        mail.setMessageBody(message.body, isHTML: false)
        for file in message.files { mail.addAttachmentData(file.bytes, mimeType: file.type, fileName: file.name) }
        return mail
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let finish: (Outcome) -> Void
        init(_ finish: @escaping (Outcome) -> Void) { self.finish = finish }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult, error: Error?) {
            switch result {
            case .sent: finish(.sent)
            case .saved: finish(.saved)
            case .cancelled: finish(.cancelled)
            default: finish(.failed)
            }
        }
    }
}

/// For people who use another mail app. The share sheet can carry files but not the address.
struct EmailShare: Identifiable {
    let id = UUID()
    let subject, body: String
    let files: [URL]

    init(_ message: EmailMessage) throws {
        subject = message.subject
        body = message.body
        files = try message.writeFiles()
    }
}

struct EmailShareSheet: UIViewControllerRepresentable {
    let share: EmailShare
    let finish: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let text = EmailText(share.body, subject: share.subject)
        let sheet = UIActivityViewController(activityItems: [text] + share.files, applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in finish(completed) }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private final class EmailText: NSObject, UIActivityItemSource {
    private let text, subject: String

    init(_ text: String, subject: String) {
        self.text = text
        self.subject = subject
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { text }
    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType type: UIActivity.ActivityType?) -> Any? { text }
    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType type: UIActivity.ActivityType?) -> String { subject }
}

/// Opens the person’s mail app. Once an app has the email, it counts as sent.
/// The share sheet doesn’t say which kind of app took it, so the person does.
struct EmailHandoff: ViewModifier {
    @Binding var message: EmailMessage?
    let sent: () -> Void
    let failed: (String) -> Void
    @Environment(\.openURL) private var openURL
    @State private var composing: EmailMessage?
    @State private var outcome: MailComposer.Outcome?
    @State private var choosing: EmailMessage?
    @State private var sharing: EmailShare?
    @State private var shared = false
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .onChange(of: message?.id) {
                guard let next = message else { return }
                message = nil
                open(next)
            }
            .sheet(item: $composing, onDismiss: finishMail) { message in
                MailComposer(message: message) {
                    outcome = $0
                    composing = nil
                }.ignoresSafeArea().interactiveDismissDisabled()
            }
            .alert("Choose your mail app next", isPresented: .presenting($choosing), presenting: choosing) { message in
                Button("Copy Address and Continue") {
                    UIPasteboard.general.string = message.to
                    do { sharing = try EmailShare(message) } catch { failed("Couldn’t prepare the files. Your draft is still here.") }
                }
                Button("Cancel", role: .cancel) {}
            } message: { message in
                Text(verbatim: "Your message and files come along. Paste \(message.to) as the recipient.")
            }
            .sheet(item: $sharing, onDismiss: {
                asking = shared
                shared = false
            }) { share in
                EmailShareSheet(share: share) {
                    shared = $0
                    sharing = nil
                }.presentationDetents([.medium, .large])
            }
            .alert("Did you send the email?", isPresented: $asking) {
                Button("I Sent It", action: sent)
                Button("Keep Draft", role: .cancel) {}
            }
    }

    private func open(_ message: EmailMessage) {
        #if DEBUG
        if Samples.requested { return sent() }
        #endif
        if MailComposer.available {
            composing = message
        } else if !message.files.isEmpty {
            choosing = message
        } else if let link = message.link {
            openURL(link) { opened in
                if opened { sent() }
                else { failed("This device has no mail app to open. Set one up, or save a bundle.") }
            }
        }
    }

    private func finishMail() {
        let result = outcome
        outcome = nil
        switch result {
        case .sent: sent()
        case .saved: failed("The email is in Mail’s drafts. This draft is still here too.")
        case .failed: failed("Mail couldn’t send this. Your draft is still here.")
        case .cancelled, nil: break
        }
    }
}
