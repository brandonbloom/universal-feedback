import AppKit
import SwiftUI
import UFB
@_spi(Apps) import UFBUI

/// The app or page that takes a report over from the composer.
@MainActor protocol Taker {
    /// What the person has to know or do there. The composer closes when it opens, so this is the last place to say it.
    func questions(about message: EmailMessage) -> [SendQuestion]
    /// Returns once the app or page has the report.
    func open(_ message: EmailMessage) async throws
}

extension Handover {
    @MainActor var taker: any Taker {
        switch self {
        case .email: DefaultMailApp()
        case .github: IssuePage()
        }
    }
}

struct DefaultMailApp: Taker {
    private static let failure = Problem("Couldn’t open your mail app. Your draft is still here.")

    private var app: URL? { URL(string: "mailto:").flatMap(NSWorkspace.shared.urlForApplication(toOpen:)) }

    // macOS says other mail apps can take files, but it drops them without an error.
    var takesFiles: Bool { app.flatMap { Bundle(url: $0) }?.bundleIdentifier == "com.apple.mail" }

    func questions(about email: EmailMessage) -> [SendQuestion] {
        var questions = [SendQuestion]()
        if let megabytes = email.oversized { questions.append(.size(megabytes: megabytes)) }
        if !takesFiles, !email.files.isEmpty { questions.append(.unattached(email.files.map(\.name))) }
        return questions
    }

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

/// GitHub in the browser. A link can’t carry files, so Finder shows them for the person to add.
struct IssuePage: Taker {
    func questions(about message: EmailMessage) -> [SendQuestion] {
        var questions = [SendQuestion]()
        if IssueForm(message)?.paste != nil { questions.append(.paste) }
        if !message.files.isEmpty { questions.append(.unattachedIssue(message.files.map(\.name))) }
        return questions
    }

    func open(_ message: EmailMessage) async throws {
        let failure = Problem("Couldn’t open your browser. Your draft is still here.")
        guard let form = IssueForm(message) else { throw failure }
        let files = try message.writeFiles()
        if let text = form.paste {
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(text, forType: .string) else {
                throw Problem("Couldn’t copy your feedback. Your draft is still here.")
            }
        }
        if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
        do { _ = try await NSWorkspace.shared.open(form.link, configuration: NSWorkspace.OpenConfiguration()) }
        catch { throw failure }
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
    /// The place in To, if it isn’t on this Mac. A security problem only goes to a private contact.
    var elsewhereMatch: DestinationMatch? {
        guard receiver == nil else { return nil }
        if let email { return DestinationPlugin.email.matches(email).first }
        let choices = external.map { [$0] } ?? pendingMatches
        guard !draft.security, choices.count == 1, choices[0].handover != nil else { return nil }
        return choices[0]
    }

    /// The same place, if another app or page takes the report over.
    var handoverMatch: DestinationMatch? { issueMatch == nil ? elsewhereMatch : nil }

    var handover: Handover? { handoverMatch?.handover }

    /// A receiver on this Mac doesn’t ask who is writing. An email shows its address, an issue its author, and a tracker knows this Mac.
    var sender: Sender {
        if let trackerSender { return Sender(known: trackerSender, name: draft.from, alwaysKnown: true) }
        let account = issueMatch.flatMap { _ in github.person }.map { Sender.Known(name: $0, icon: Sender.account) }
        return Sender(known: account ?? elsewhereMatch?.handover?.learns, name: draft.from, alwaysKnown: elsewhereMatch != nil)
    }

    func useEmail(_ value: String) {
        guard destination == nil, !busy, let address = EmailMessage.address(value) else { return }
        external = nil
        usesTracker = false
        email = address
        unfinished = nil
    }

    /// Hand the draft to the app or page that the destination opens. From then on it counts as sent.
    func handOver(confirmed: LocalSendChecks? = nil, dismiss: () -> Void) async {
        finishDestination()
        guard !busy, !capture.active, !capture.preparing, report == nil,
              let match = handoverMatch, let handover = match.handover else { return }
        guard !sender.brokenPromise else {
            status = Sender.brokenPromiseNote
            return
        }
        if let problem = await missingRepository(match) {
            status = problem
            return
        }
        guard let reviewed = await open(match, by: handover, confirmed: confirmed) else { return }
        remember(reviewed)
        didSend?(reviewed, nil)
        if library != nil {
            guard await deleteDraft(localID) else {
                status = "Your feedback is open in another app. Delete the saved draft when storage is available."
                return
            }
        } else { reset() }
        dismiss()
    }

    /// The draft that opened there, or nil if nothing did.
    private func open(_ match: DestinationMatch, by handover: Handover, confirmed: LocalSendChecks?) async -> ReviewedDraft? {
        busy = true
        defer { busy = false }
        await suggestTitle(whileBusy: true)
        do {
            let draftID = draft.id
            let screenshotID = capture.automatic?.id
            let asked = ruleQuestions, kept = keptSecrets
            let snapshot = try await reviewedInBackground()
            let signature = handover.signs ? draft.signature() : nil
            let (message, content) = await Task.detached {
                // An address is expected in an email. A password isn’t.
                (EmailMessage(to: match.name, draft: snapshot.draft, fields: snapshot.report.fields, signature: signature),
                 snapshot.questions(kept: kept, checksAddresses: handover.isOpen))
            }.value
            guard handoverMatch == match, draftID == draft.id, capture.automatic?.id == screenshotID else {
                status = "Draft or screenshot changed. Check it and try again."
                return nil
            }
            let taker = takers[handover] ?? handover.taker
            let checks = LocalSendChecks(id: draftID, endpoint: match.url, questions: content + asked + taker.questions(about: message),
                                         screenshotID: screenshotID)
            guard passes(checks, confirmed: confirmed, endpoint: match.url) else { return nil }
            status = ""
            try await taker.open(message)
            return snapshot
        } catch { status = explain(error) ?? "Couldn’t open this. Your draft is still here." }
        return nil
    }
}
