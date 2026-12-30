import SwiftUI
@_spi(Apps) import UFB
@_spi(Apps) import UFBUI

/// The GitHub account on this Mac, as GitHub’s own `gh` tool knows it.
///
/// UFB keeps only the account’s name. It asks `gh` for the token each time, so signing out there ends it here.
@MainActor
final class GitHubAccount: ObservableObject {
    struct SignedIn: Sendable {
        let person, token: String
    }

    nonisolated static let signedOut = "Sign in to GitHub with “gh auth login” in Terminal, then try again."

    /// The account’s name, or nil if nobody is signed in.
    @Published private(set) var person: String?
    /// What GitHub said about each repository since the app opened.
    @Published private(set) var repositories: [String: GitHubIssues.Repository] = [:]
    private let ask: @Sendable () async -> SignedIn?
    private let connection: Connection

    /// - Parameters:
    ///   - person: Who was signed in last. Nil until `ask` says.
    ///   - ask: Nobody is signed in unless a test, a sample or `tool` says so.
    init(person: String? = nil, connection: Connection = .direct, ask: @escaping @Sendable () async -> SignedIn? = { nil }) {
        self.person = person
        self.connection = connection
        self.ask = ask
    }

    /// The account in `gh`.
    static func tool() -> GitHubAccount { GitHubAccount { await GitHubTool.signedIn() } }

    @discardableResult
    private func current() async -> SignedIn? {
        let found = await ask()
        if person != found?.person {
            person = found?.person
            repositories = [:] // Another account may do other things.
        }
        return found
    }

    func refresh() async { await current() }

    /// GitHub, as this person.
    func issues() async throws -> GitHubIssues {
        guard let account = await current() else { throw Problem(Self.signedOut) }
        return try GitHubIssues(person: account.person, token: account.token, using: connection)
    }

    /// Ask GitHub what this person may do there. This says nothing about the draft.
    func look(up name: String) async throws -> GitHubIssues.Repository {
        let found = try await issues().repository(name)
        repositories[name] = found
        return found
    }

    /// Read a sent report, on GitHub or from a receiver on this Mac.
    func report(_ address: URL, using connection: Connection) async throws -> TrackedReport {
        guard GitHubIssues.owns(address) else { return try await connection.report(address) }
        return try await issues().report(address)
    }

    /// Whether GitHub takes these files from this person, as far as this Mac knows.
    func takes(_ files: [Evidence], in name: String) -> Bool {
        files.isEmpty || repositories[name]?.takesFiles == true
            && files.allSatisfy { GitHubIssues.accepts($0.info.mediaType, size: $0.bytes.count) }
    }
}

/// Runs `gh`. An app opened from the Dock doesn’t have the shell’s path, so this looks where installers put it.
enum GitHubTool {
    static func signedIn() async -> GitHubAccount.SignedIn? {
        guard let tool = find() else { return nil }
        // Neither of these contacts GitHub.
        async let person = run(tool, ["config", "get", "user", "--host", "github.com"])
        async let token = run(tool, ["auth", "token", "--hostname", "github.com"])
        guard let person = await person, let token = await token else { return nil }
        return GitHubAccount.SignedIn(person: person, token: token)
    }

    static func find(home: URL = .homeDirectory, path: String? = ProcessInfo.processInfo.environment["PATH"]) -> URL? {
        let places = (path ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
            + ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/run/current-system/sw/bin", "/etc/profiles/per-user/\(NSUserName())/bin"]
            + [".local/bin", ".local/share/mise/shims", ".nix-profile/bin", "bin"].map { home.appendingPathComponent($0).path }
        return places.map { URL(fileURLWithPath: $0).appendingPathComponent("gh") }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// What the tool printed, or nil if it failed, printed nothing or took too long.
    static func run(_ tool: URL, _ arguments: [String], limit: TimeInterval = 10) async -> String? {
        await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe()
                process.executableURL = tool
                process.arguments = arguments
                process.environment = ProcessInfo.processInfo.environment
                    .merging(["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"]) { $1 }
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return answer.resume(returning: nil) }
                let timer = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: timer)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timer.cancel()
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                answer.resume(returning: process.terminationStatus == 0 && !text.isEmpty ? text : nil)
            }
        }
    }
}

extension Composer {
    /// The repository in To, if this Mac sends the report there itself instead of opening GitHub’s page.
    var issueMatch: DestinationMatch? {
        guard let match = elsewhereMatch, match.handover == .github else { return nil }
        // A retry, or an answer, has nowhere else to go.
        if destination != nil || question != nil { return match }
        return github.person != nil && !usesBrowser && github.takes(draft.files, in: match.name) ? match : nil
    }

    /// Changes when it is time to look at the repository again.
    var issueLookup: [String] {
        guard let match = elsewhereMatch, match.handover == .github else { return [] }
        return [match.name, github.person ?? "", draft.files.isEmpty ? "" : "files"]
    }

    /// Find out who is signed in, and whether GitHub takes files from them, before the button has to say what it does.
    func prepareIssue() async {
        guard let match = elsewhereMatch, match.handover == .github else { return }
        await github.refresh()
        guard github.person != nil, !draft.files.isEmpty, github.repositories[match.name] == nil else { return }
        _ = try? await github.look(up: match.name)
    }

    /// Why GitHub’s page can’t help either, if the account can’t find the repository. The person may still ask for the page.
    func missingRepository(_ match: DestinationMatch) async -> String? {
        guard match.handover == .github, !usesBrowser, github.person != nil, github.repositories[match.name] == nil else { return nil }
        busy = true
        defer { busy = false }
        do { _ = try await github.look(up: match.name) } catch let refusal as RefusedReport where refusal.status == 404 {
            return Problem.gitHub(refusal, at: match.name).localizedDescription
        } catch {}
        return nil
    }

    /// What to ask before other people can read this on GitHub, or a reason not to send it.
    func issueQuestions(_ match: DestinationMatch, about reviewed: ReviewedDraft, kept: Set<String>) async throws -> [SendQuestion] {
        let repository: GitHubIssues.Repository
        do { repository = try await github.look(up: match.name) } catch {
            let reason = Problem.gitHub(error, at: match.name)
            throw reason is Problem || reason is GitHubRefusal ? reason : Problem("Couldn’t reach GitHub. Your draft is still here.")
        }
        guard question != nil || repository.takesIssues else { throw Problem("\(match.name) doesn’t take issues.") }
        guard github.takes(reviewed.draft.files, in: match.name) else {
            throw Problem(repository.takesFiles ? "GitHub can’t take one of these files. Remove it and try again."
                          : "GitHub takes files only from people who can push to \(match.name). Remove them and try again.")
        }
        let open = !repository.isPrivate && !choices.trusts(placeID)
        let questions = await Task.detached { reviewed.questions(kept: kept, checksAddresses: open) }.value
        return (open ? [.site(.public, to: nil)] : []) + questions
    }
}

extension ReviewedDraft {
    /// Open an issue, or add a comment to one. Sending again after a failure is safe.
    @MainActor func send(to match: DestinationMatch, answering question: Question?, as account: GitHubAccount) async throws -> Delivery {
        do {
            let github = try await account.issues()
            let message = { (links: [String: URL]) in
                EmailMessage(to: match.name, draft: draft, fields: report.fields, signature: nil, links: links)
            }
            let plain = message([:])
            let files = plain.files.map { GitHubIssues.File(name: $0.name, type: $0.type, bytes: $0.bytes) }
            if let question {
                return try await github.reply(report.id, files: files, to: question.address) { message($0).body }
            }
            return try await github.open(report.id, title: plain.subject, files: files,
                                         in: github.repository(match.name)) { message($0).body }
        } catch { throw Problem.gitHub(error, at: match.name) }
    }
}

/// GitHub answered, and didn’t take the report.
struct GitHubRefusal: LocalizedError {
    let errorDescription: String?
}

extension Problem {
    /// GitHub’s refusals in words. Any other error stays as it is, because the report may have arrived.
    fileprivate static func gitHub(_ error: Error, at name: String) -> Error {
        guard let refusal = error as? RefusedReport, (300..<500).contains(refusal.status) else { return error }
        switch refusal.status {
        case 401: return GitHubRefusal(errorDescription: "GitHub no longer accepts this sign-in. " + GitHubAccount.signedOut)
        case 300..<400: return GitHubRefusal(errorDescription: "\(name) has moved. Enter its new address in To.")
        case 404: return GitHubRefusal(errorDescription: "GitHub can’t find \(name), or your account can’t use it.")
        default: return GitHubRefusal(errorDescription: ["GitHub refused this", refusal.detail].compactMap { $0 }.joined(separator: ": "))
        }
    }
}

/// Who `gh` is signed in as.
struct GitHubAccountSection: View {
    @ObservedObject var github: GitHubAccount
    @State private var checked = false
    @Environment(\.controlActiveState) private var active

    var body: some View {
        Section("Accounts") {
            LabeledContent {
                if let person = github.person {
                    Text(verbatim: person).textSelection(.enabled)
                } else if checked {
                    Text(verbatim: "gh auth login").monospaced().textSelection(.enabled)
                        .help("Run this in Terminal to sign in")
                }
            } label: {
                Label { Text(verbatim: "GitHub") } icon: { DestinationGlyph(DestinationIcon.github) }
                if checked, github.person == nil { Text("Not signed in") }
            }
            // Signing in happens in Terminal, so look again when the person comes back.
            .task(id: active) {
                await github.refresh()
                checked = true
            }
        }
    }
}
