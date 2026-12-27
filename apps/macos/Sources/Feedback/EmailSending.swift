import AppKit
import SwiftUI
@_spi(Apps) import UFBUI

@MainActor protocol MailApp {
    /// Whether the email arrives with its files attached.
    var takesFiles: Bool { get }
    /// Returns once the mail app has the email.
    func open(_ email: EmailMessage) async throws
}

struct DefaultMailApp: MailApp {
    private static let failure = Problem("Couldn’t open your mail app. Your draft is still here.")

    private var app: URL? { URL(string: "mailto:").flatMap(NSWorkspace.shared.urlForApplication(toOpen:)) }

    // macOS says other mail apps can take files, but it drops them without an error.
    var takesFiles: Bool { app.flatMap { Bundle(url: $0) }?.bundleIdentifier == "com.apple.mail" }

    func open(_ email: EmailMessage) async throws {
        guard let link = email.link, app != nil else {
            throw Problem("This Mac has no mail app to open. Save a bundle, or set up a mail app and try again.")
        }
        let files = try email.writeFiles()
        if takesFiles, let service = NSSharingService(named: .composeEmail) {
            let items: [Any] = [email.body] + files
            service.recipients = [email.to]
            service.subject = email.subject
            if service.canPerform(withItems: items) {
                guard await MailSharing().perform(service, with: items) else { throw Self.failure }
                return
            }
            if !files.isEmpty { throw Problem("Mail couldn’t take the files. Your draft is still here.") }
        }
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
        do { _ = try await NSWorkspace.shared.open(link, configuration: NSWorkspace.OpenConfiguration()) }
        catch { throw Self.failure }
    }
}

/// Waits for Mail to come forward, so closing the composer can’t pull the focus back or hide a failure.
@MainActor private final class MailSharing: NSObject, @preconcurrency NSSharingServiceDelegate {
    private var finished = false
    private var failed = false

    /// Returns false if macOS says that Mail didn’t get the email. It doesn’t always report back.
    func perform(_ service: NSSharingService, with items: [Any]) async -> Bool {
        service.delegate = self
        service.perform(withItems: items)
        for _ in 0..<30 where !finished && NSApp.isActive { try? await Task.sleep(for: .milliseconds(100)) }
        return !failed
    }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { finished = true }
    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        finished = true
        failed = true
    }
}

extension Composer {
    /// A receiver on this Mac doesn’t ask who is writing, but an email shows its address and a tracker knows this Mac.
    var sender: Sender {
        if let trackerSender { return Sender(known: trackerSender, name: draft.from, alwaysKnown: true) }
        return email == nil ? Sender(name: draft.from) : Sender(known: .email, name: draft.from, alwaysKnown: true)
    }

    func useEmail(_ value: String) {
        guard destination == nil, !busy, let address = EmailMessage.address(value) else { return }
        external = nil
        usesTracker = false
        email = address
        unfinished = nil
    }

    /// Hand the draft to the person’s own mail app. From then on it counts as sent.
    func openEmail(confirmed: LocalSendChecks? = nil, dismiss: () -> Void) async {
        guard !busy, !capture.active, !capture.preparing, report == nil, let address = email else { return }
        guard !sender.brokenPromise else {
            status = Sender.brokenPromiseNote
            return
        }
        guard let reviewed = await handOver(to: address, confirmed: confirmed) else { return }
        remember(reviewed)
        didSend?(reviewed, nil)
        if library != nil {
            guard await deleteDraft(localID) else {
                status = "Your email is open in your mail app. Delete the saved draft when storage is available."
                return
            }
        } else { reset() }
        dismiss()
    }

    /// The draft that the mail app opened, or nil if it has none.
    private func handOver(to address: String, confirmed: LocalSendChecks?) async -> ReviewedDraft? {
        busy = true
        defer { busy = false }
        await suggestTitle(whileBusy: true)
        do {
            let draftID = draft.id
            let screenshotID = capture.automatic?.id
            let asked = ruleQuestions, kept = keptSecrets
            let snapshot = try await reviewedInBackground()
            let signature = draft.signature()
            let takesFiles = mailApp.takesFiles
            let (message, questions) = await Task.detached {
                let message = EmailMessage(to: address, draft: snapshot.draft, fields: snapshot.report.fields, signature: signature)
                // An address is expected in an email. A password isn’t.
                var questions = snapshot.questions(kept: kept) + asked
                if let megabytes = message.oversized { questions.append(.size(megabytes: megabytes)) }
                // The composer closes when the email opens, so this is the last place to say it.
                if !takesFiles, !message.files.isEmpty { questions.append(.unattached(message.files.map(\.name))) }
                return (message, questions)
            }.value
            guard email == address, draftID == draft.id, capture.automatic?.id == screenshotID else {
                status = "Draft or screenshot changed. Check it and try again."
                return nil
            }
            guard let endpoint = checkedEndpoint else { return nil }
            let checks = LocalSendChecks(id: draftID, endpoint: endpoint, questions: questions, screenshotID: screenshotID)
            guard passes(checks, confirmed: confirmed, endpoint: endpoint) else { return nil }
            status = ""
            try await mailApp.open(message)
            return snapshot
        } catch { status = explain(error) ?? "Couldn’t open the email. Your draft is still here." }
        return nil
    }
}
