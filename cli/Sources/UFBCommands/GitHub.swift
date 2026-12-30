import Foundation
@_spi(Apps) import UFB

/// Runs GitHub’s own `gh` tool. An app opened from the Dock doesn’t have the shell’s path, so this looks where installers put it.
public enum GitHubTool {
    public struct Account: Sendable {
        public let person, token: String

        public init(person: String, token: String) {
            self.person = person
            self.token = token
        }
    }

    public static let signedOut = "Sign in to GitHub with “gh auth login” in Terminal, then try again."

    public static func signedIn() async -> Account? {
        guard let tool = find() else { return nil }
        // Neither of these contacts GitHub.
        async let person = run(tool, ["config", "get", "user", "--host", "github.com"])
        async let token = run(tool, ["auth", "token", "--hostname", "github.com"])
        guard let person = await person, let token = await token else { return nil }
        return Account(person: person, token: token)
    }

    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            path: String? = ProcessInfo.processInfo.environment["PATH"]) -> URL? {
        let places = (path ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
            + ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin", "/run/current-system/sw/bin", "/etc/profiles/per-user/\(NSUserName())/bin"]
            + [".local/bin", ".local/share/mise/shims", ".nix-profile/bin", "bin"].map { home.appendingPathComponent($0).path }
        return places.map { URL(fileURLWithPath: $0).appendingPathComponent("gh") }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// What the tool printed, or nil if it failed, printed nothing or took too long.
    public static func run(_ tool: URL, _ arguments: [String], limit: TimeInterval = 10) async -> String? {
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

/// GitHub answered, and didn’t take the report.
public struct GitHubRefusal: LocalizedError {
    public let errorDescription: String?

    /// GitHub’s refusals in words. Any other error stays as it is, because the report may have arrived.
    public static func explaining(_ error: Error, at name: String) -> Error {
        guard let refusal = error as? RefusedReport, (300..<500).contains(refusal.status) else { return error }
        switch refusal.status {
        case 401: return Self(errorDescription: "GitHub no longer accepts this sign-in. " + GitHubTool.signedOut)
        case 300..<400: return Self(errorDescription: "\(name) has moved. Use its new address.")
        case 404: return Self(errorDescription: "GitHub can’t find \(name), or your account can’t use it.")
        default: return Self(errorDescription: ["GitHub refused this", refusal.detail].compactMap { $0 }.joined(separator: ": "))
        }
    }
}

/// A repository, as the person that `gh` knows.
struct IssueDesk {
    let name: String
    let github: GitHubIssues

    init(_ name: String) async throws {
        guard let account = await CommandHost.current.account() else { throw Problem(GitHubTool.signedOut) }
        self.name = name
        github = try GitHubIssues(person: account.person, token: account.token, using: CommandHost.current.connection)
    }

    func read(_ address: URL) async throws -> TrackedReport {
        do { return try await github.report(address) } catch { throw GitHubRefusal.explaining(error, at: name) }
    }

    /// Open an issue, or add a comment to one.
    func send(_ writing: Writing, answering address: URL?, openly: Bool, announce: () -> Void) async throws -> Delivery {
        do {
            let repository = try await github.repository(name)
            guard repository.isPrivate || openly else {
                throw Problem("Anyone can read \(name). Add --public to send there anyway.")
            }
            guard address != nil || repository.takesIssues else { throw Problem("\(name) doesn’t take issues.") }
            let report = writing.report
            let files = report.files.sorted { $0.key < $1.key }.map { path, bytes in
                GitHubIssues.File(name: String(path.split(separator: "/").last!), type: mediaType(path), bytes: bytes)
            }
            // GitHub shows few kinds of files, and only from people who can push.
            guard files.isEmpty || repository.takesFiles && files.allSatisfy(\.isAccepted) else {
                throw Problem("GitHub can’t take these files in \(name) from this account.")
            }
            func body(_ links: [String: URL]) -> String {
                let shown = report.files.keys.sorted().compactMap { path -> String? in
                    let name = String(path.split(separator: "/").last!)
                    return links[name].map { GitHubIssues.markdown(name, type: mediaType(path), at: $0) }
                }
                let parts = [report.message] + shown + [GitHubIssues.details(report.fields)]
                return parts.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n\n")
            }
            announce()
            if let address { return try await github.reply(report.id, files: files, to: address, body: body) }
            return try await github.open(report.id, title: report.fields["subject"] ?? GitHubIssues.title(report.message),
                                         files: files, in: repository, body: body)
        } catch { throw GitHubRefusal.explaining(error, at: name) }
    }
}

private func mediaType(_ path: String) -> String {
    let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
                 "svg": "image/svg+xml", "mp4": "video/mp4", "mov": "video/quicktime", "webm": "video/webm"]
    return types[(path as NSString).pathExtension.lowercased()] ?? "application/octet-stream"
}
