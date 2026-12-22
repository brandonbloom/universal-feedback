import AppKit
import SwiftUI
import UFB

/// The mail app has the email. Nothing here means that it was sent.
struct EmailHandoff: Equatable {
    /// Files the person still has to attach.
    var missing: [String] = []

    var message: String {
        if missing.isEmpty { return "Your email is open in your mail app. Send it from there." }
        return "Your email is open in your mail app. Attach \(missing.formatted()) from the Finder window, then send it."
    }
}

@MainActor protocol MailApp {
    func open(_ email: EmailMessage) throws -> EmailHandoff
}

struct DefaultMailApp: MailApp {
    func open(_ email: EmailMessage) throws -> EmailHandoff {
        guard let link = email.link, let app = NSWorkspace.shared.urlForApplication(toOpen: link) else {
            throw Problem("This Mac has no mail app to open. Save a bundle, or set up a mail app and try again.")
        }
        let files = try email.writeFiles()
        // macOS says other mail apps can take files, but it drops them without an error.
        if Bundle(url: app)?.bundleIdentifier == "com.apple.mail",
           let service = NSSharingService(named: .composeEmail) {
            let items: [Any] = [email.body] + files
            service.recipients = [email.to]
            service.subject = email.subject
            if service.canPerform(withItems: items) {
                service.perform(withItems: items)
                return EmailHandoff()
            }
        }
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
        guard NSWorkspace.shared.open(link) else {
            throw Problem("Couldn’t open your mail app. Your draft is still here.")
        }
        return EmailHandoff(missing: email.files.map(\.name))
    }
}

extension LocalSendChecks {
    init?(email: EmailMessage, report: Report, draftID: UUID, screenshotID: UUID?) throws {
        let manifest = report.manifest
        let attachments = SendChecks(message: manifest.message ?? "", mediaTypes: manifest.artifacts.map(\.mediaType))
        let offered = [.screenshot, .both].contains(attachments?.missing) ? screenshotID : nil
        var warnings = [String]()
        if let attachments { warnings.append(attachments.message) }
        if offered != nil {
            warnings.append("You can add the suggested screenshot and check it for private details, or continue without it.")
        }
        let parts = Dictionary(uniqueKeysWithValues: report.files.map { ($0.id, $0.bytes) })
        warnings += try email.warnings(for: manifest, parts: parts)
        guard !warnings.isEmpty, let link = URL(string: "mailto:" + email.to) else { return nil }
        id = draftID
        endpoint = link
        missing = attachments?.missing
        self.screenshotID = offered
        message = (["Email \(email.to)?"] + warnings).joined(separator: "\n\n")
    }
}

extension Composer {
    func useEmail(_ value: String) {
        guard destination == nil, !busy, let address = EmailMessage.address(value) else { return }
        email = address
    }

    /// Hand the draft to the person’s own mail app. The draft stays until they say it was sent.
    func openEmail(confirmed: LocalSendChecks? = nil) async {
        guard !busy, !capture.active, !capture.preparing, report == nil, let address = email else { return }
        busy = true
        defer { busy = false }
        await suggestTitle(whileBusy: true)
        do {
            let draftID = draft.id
            let screenshotID = capture.automatic?.id
            let snapshot = try draft.review()
            let mention = mentionsUFB
            let (message, checks) = try await Task.detached {
                let message = EmailMessage(to: address, manifest: snapshot.manifest, files: snapshot.files, mention: mention)
                return (message, try LocalSendChecks(email: message, report: snapshot,
                                                     draftID: draftID, screenshotID: screenshotID))
            }.value
            guard email == address, draftID == draft.id, capture.automatic?.id == screenshotID else {
                status = "Draft or screenshot changed. Check it and try again."
                return
            }
            if let checks, checks != confirmed {
                sendChecks = checks
                return
            }
            sendChecks = nil
            if let confirmed, confirmed != checks {
                status = "The draft or address changed. Check it and try again."
                return
            }
            status = ""
            emailed = try mailApp.open(message)
        } catch FeedbackError.invalid {
            status = "Write a message or choose a file."
        } catch { status = (error as? Problem)?.localizedDescription ?? "Couldn’t open the email. Your draft is still here." }
    }

    /// Only the person knows whether the mail app sent it.
    func finishEmail(dismiss: () -> Void) async {
        guard !busy, emailed != nil, email != nil, let manifest = try? draft.review().manifest else { return }
        didSend?(manifest)
        if library != nil {
            guard await deleteDraft(localID) else { return }
        } else { reset() }
        dismiss()
    }
}

struct EmailNotes: View {
    @ObservedObject var model: Composer
    let dismiss: () -> Void

    var body: some View {
        if let handoff = model.emailed {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: handoff.message).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("I Sent It") { Task { await model.finishEmail(dismiss: dismiss) } }
                    .help("Move this draft to sent feedback")
            }
        }
        HStack {
            Text(EmailMessage.addressNote)
            Spacer()
            Toggle("Mention UFB", isOn: $model.mentionsUFB)
                .toggleStyle(.checkbox)
                .help("Ends the email with “\(EmailMessage.mention)”")
        }
        .font(.caption).foregroundStyle(.secondary)
        if model.mentionsUFB {
            Text(verbatim: EmailMessage.mention).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
