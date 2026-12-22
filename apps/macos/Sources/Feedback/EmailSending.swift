import AppKit
import SwiftUI

@MainActor protocol MailApp {
    /// Names of files the person has to attach by hand.
    func unattached(_ email: EmailMessage) -> [String]
    /// Returns once the mail app has the email. Throws if it never got it.
    func open(_ email: EmailMessage) async throws
}

struct DefaultMailApp: MailApp {
    private func app(for link: URL?) throws -> (link: URL, app: URL, isMail: Bool) {
        guard let link, let app = NSWorkspace.shared.urlForApplication(toOpen: link) else {
            throw Problem("This Mac has no mail app to open. Save a bundle, or set up a mail app and try again.")
        }
        return (link, app, Bundle(url: app)?.bundleIdentifier == "com.apple.mail")
    }

    // macOS says other mail apps can take files, but it drops them without an error.
    func unattached(_ email: EmailMessage) -> [String] {
        guard let target = try? app(for: email.link), !target.isMail else { return [] }
        return email.files.map(\.name)
    }

    func open(_ email: EmailMessage) async throws {
        let target = try app(for: email.link)
        let files = try email.writeFiles()
        if target.isMail, let service = NSSharingService(named: .composeEmail) {
            let items: [Any] = [email.body] + files
            service.recipients = [email.to]
            service.subject = email.subject
            if service.canPerform(withItems: items) { return try await MailSharing().perform(service, with: items) }
        }
        if target.isMail, !files.isEmpty { throw Problem("Mail couldn’t take the files. Your draft is still here.") }
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
        do { _ = try await NSWorkspace.shared.open(target.link, configuration: NSWorkspace.OpenConfiguration()) }
        catch { throw Problem("Couldn’t open your mail app. Your draft is still here.") }
    }
}

/// Waits for Mail to come forward, so closing the composer can’t pull the focus back or hide a failure.
@MainActor private final class MailSharing: NSObject, @preconcurrency NSSharingServiceDelegate {
    private var finished = false
    private var failed = false

    func perform(_ service: NSSharingService, with items: [Any]) async throws {
        service.delegate = self
        service.perform(withItems: items)
        // Mail doesn’t always report back.
        for _ in 0..<30 where !finished && NSApp.isActive { try? await Task.sleep(for: .milliseconds(100)) }
        if failed { throw Problem("Couldn’t open the email in Mail. Your draft is still here.") }
    }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { finished = true }
    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        finished = true
        failed = true
    }
}

extension LocalSendChecks {
    init?(email: EmailMessage, reviewed: ReviewedDraft, screenshotID: UUID?, unattached: [String] = []) {
        let draft = reviewed.draft
        let attachments = SendChecks(message: draft.message, mediaTypes: draft.files.map(\.info.mediaType))
        let offered = [.screenshot, .both].contains(attachments?.missing) ? screenshotID : nil
        var warnings = [String]()
        if let attachments { warnings.append(attachments.message) }
        if offered != nil {
            warnings.append("You can add the suggested screenshot and check it for private details, or continue without it.")
        }
        warnings += email.warnings(for: reviewed.report)
        // The composer closes next, so this can’t wait until the mail app is open.
        if !unattached.isEmpty {
            warnings.append("Your mail app can’t take files from here. Attach \(unattached.formatted()) from the Finder window that opens.")
        }
        guard !warnings.isEmpty, let link = URL(string: "mailto:" + email.to) else { return nil }
        id = draft.id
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
        unfinished = nil
    }

    /// Hand the draft to the person’s own mail app. From there it counts as sent.
    func openEmail(confirmed: LocalSendChecks? = nil, dismiss: () -> Void) async {
        guard !busy, !capture.active, !capture.preparing, report == nil, let address = email else { return }
        busy = true
        defer { busy = false }
        await suggestTitle(whileBusy: true)
        let reviewed: ReviewedDraft
        do {
            let draftID = draft.id
            let screenshotID = capture.automatic?.id
            let snapshot = try draft.review()
            let mention = mentionsUFB
            let mailApp = mailApp
            let (message, checks) = await Task.detached {
                let message = EmailMessage(to: address, draft: snapshot.draft, fields: snapshot.report.fields, mention: mention)
                return (message, LocalSendChecks(email: message, reviewed: snapshot, screenshotID: screenshotID,
                                                 unattached: await mailApp.unattached(message)))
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
            try await mailApp.open(message)
            reviewed = snapshot
        } catch {
            status = explain(error) ?? "Couldn’t open the email. Your draft is still here."
            return
        }
        didSend?(reviewed, nil)
        busy = false
        if library != nil {
            guard await deleteDraft(localID) else {
                status = "Your email is open. Delete the saved local draft when storage is available."
                return
            }
        } else { reset() }
        dismiss()
    }
}

struct EmailNotes: View {
    @ObservedObject var model: Composer

    var body: some View {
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
