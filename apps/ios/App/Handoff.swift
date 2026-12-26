import MessageUI
import SwiftUI
import UFB
@_spi(Apps) import UFBUI

extension Report {
    /// The address when this goes out as an ordinary email.
    var email: String? { EmailMessage.address(destination) }

    /// The destination, if another app or page takes the report over. A security problem only goes to a private contact.
    /// - Parameter contact: Where the site wants security problems, if that isn’t the address the person typed.
    func handoverMatch(contact: String? = nil) -> DestinationMatch? {
        let typed = DestinationPlugin.matches(destination).first { $0.handover != nil }
        if let typed, !security || typed.handover?.isOpen == false { return typed }
        return contact.flatMap { DestinationPlugin.email.matches($0).first }
    }

    /// What the app or page gets.
    func handedMessage(contact: String? = nil) throws -> EmailMessage? {
        guard let match = handoverMatch(contact: contact) else { return nil }
        return EmailMessage(to: match.name, draft: self, fields: try written().fields,
                            signature: match.handover?.signs == true ? signature() : nil)
    }

    /// A mail app has it, or the person said that they sent it. There is no receipt.
    mutating func markHandedOver(contact: String? = nil) throws {
        guard handoverMatch(contact: contact) != nil, frozen == nil else { throw Issue.endpoint }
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
                    do { sharing = try EmailShare(message) } catch { failed("Couldn’t prepare the files.") }
                }
                Button("Cancel", role: .cancel) {}
            } message: { message in
                Text(verbatim: "Paste \(message.to) as the recipient.")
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
                else { failed("This device has no mail app to open. Set one up, or save a copy.") }
            }
        }
    }

    private func finishMail() {
        let result = outcome
        outcome = nil
        switch result {
        case .sent: sent()
        case .saved: failed("The email is in Mail’s drafts.")
        case .failed: failed("Mail couldn’t send this.")
        case .cancelled, nil: break
        }
    }
}

/// Saves copies of files where another app can pick them.
private struct FileSaver: UIViewControllerRepresentable {
    let files: [URL]
    let finish: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: files, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finish: (Bool) -> Void
        init(_ finish: @escaping (Bool) -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(true) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(false) }
    }
}

/// Opens GitHub’s page for a new issue. A link can’t carry files, so the person saves those first.
/// Only the person knows whether they submitted it.
struct IssueHandoff: ViewModifier {
    private struct Files: Identifiable {
        let id = UUID()
        let urls: [URL]
    }

    @Binding var message: EmailMessage?
    let sent: () -> Void
    let failed: (String) -> Void
    @Environment(\.openURL) private var openURL
    @State private var form: IssueForm?
    @State private var preparing: EmailMessage?
    @State private var saving: Files?
    /// The file picker closes by itself, sometimes before it says what happened.
    @State private var saved = false
    @State private var pickerClosed = false
    @State private var asking = false

    func body(content: Content) -> some View {
        content
            .onChange(of: message?.id) {
                guard let next = message else { return }
                message = nil
                saved = false
                pickerClosed = false
                form = IssueForm(next)
                if next.files.isEmpty, form?.paste == nil { open() } else { preparing = next }
            }
            .alert(preparing?.files.isEmpty == false ? "Save your files first" : "Paste your feedback on GitHub",
                   isPresented: .presenting($preparing), presenting: preparing) { message in
                Button(message.files.isEmpty ? "Copy and Continue" : "Save Files…") {
                    guard !message.files.isEmpty else { return open() }
                    do { saving = Files(urls: try message.writeFiles()) } catch { failed("Couldn’t prepare the files.") }
                }
                Button("Cancel", role: .cancel) {}
            } message: { message in
                Text(verbatim: Self.steps(message, pastes: form?.paste != nil))
            }
            .sheet(item: $saving, onDismiss: {
                pickerClosed = true
                openAfterSaving()
            }) { files in
                FileSaver(files: files.urls) {
                    saved = $0
                    saving = nil
                    openAfterSaving()
                }.ignoresSafeArea()
            }
            .alert("Did you submit the issue?", isPresented: $asking) {
                Button("I Submitted It", action: sent)
                Button("Keep Draft", role: .cancel) {}
            }
    }

    static func steps(_ message: EmailMessage, pastes: Bool) -> String {
        [message.files.isEmpty ? nil : "Then add \(message.files.map(\.name).formatted()) to the issue.",
         pastes ? "Your feedback is too long for a link. UFB copies it for you to paste." : nil].compactMap { $0 }.joined(separator: " ")
    }

    private func openAfterSaving() {
        guard saved, pickerClosed else { return }
        saved = false
        open()
    }

    private func open() {
        guard let form else { return failed("Couldn’t open GitHub.") }
        if let text = form.paste { UIPasteboard.general.string = text }
        #if DEBUG
        if Samples.requested { return asking = true }
        #endif
        openURL(form.link) { opened in
            if opened { asking = true } else { failed("Couldn’t open GitHub.") }
        }
    }
}
