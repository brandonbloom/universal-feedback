import Foundation
@_spi(Apps) import UFB

/// The program that runs the commands: a plain executable, or an app that can prove itself to a tracker.
public struct CommandHost: Sendable {
    /// The tool that reports name in `via`.
    public var via: String
    /// Where feedback goes if nobody says.
    public var preset: String?
    /// Reaches the part of a tracker for devices, if this program can prove itself there.
    public var proves: @Sendable (_ resource: String) -> Connection?
    /// Who is signed in to GitHub.
    public var account: @Sendable () async -> GitHubTool.Account?
    /// The installed app’s executable, if it has to do what this program can’t.
    public var app: URL?
    public var connection: Connection

    public init(via: String, preset: String? = nil, app: URL? = nil, connection: Connection = .direct,
                account: @escaping @Sendable () async -> GitHubTool.Account? = { await GitHubTool.signedIn() },
                proves: @escaping @Sendable (_ resource: String) -> Connection? = { _ in nil }) {
        self.via = via
        self.preset = preset
        self.app = app
        self.connection = connection
        self.account = account
        self.proves = proves
    }

    @TaskLocal static var current = CommandHost(via: "ufb")

    /// The `ufb` executable. On a Mac, the installed app talks to trackers that have to know it.
    public static var shell: CommandHost {
        #if os(macOS)
        CommandHost(via: "ufb", preset: chosenPlace ?? installedPlace(), app: installedApp)
        #else
        CommandHost(via: "ufb", preset: chosenPlace)
        #endif
    }

    /// The place in `UFB_URL`.
    public static var chosenPlace: String? {
        ProcessInfo.processInfo.environment["UFB_URL"].flatMap { $0.isEmpty ? nil : $0 }
    }

    #if os(macOS)
    private static var installedApp: URL? {
        let environment = ProcessInfo.processInfo.environment
        let app = environment["UFB_APP"].map { URL(fileURLWithPath: $0) }
            ?? .homeDirectory.appendingPathComponent("Library/Application Support/UFB/Dogfood/Current.app")
        let program = app.appendingPathComponent("Contents/MacOS/Feedback")
        return FileManager.default.isExecutableFile(atPath: program.path) ? program : nil
    }

    /// Where the login job tells the installed app to send.
    public static func installedPlace(_ job: URL = .homeDirectory.appendingPathComponent("Library/LaunchAgents/com.fulbloom.ufb.composer.plist")) -> String? {
        guard let data = try? Data(contentsOf: job),
              let settings = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let arguments = settings["ProgramArguments"] as? [String] else { return nil }
        for flag in ["-UFBTracker", "-UFBPort"] {
            if let index = arguments.firstIndex(of: flag), index + 1 < arguments.count { return arguments[index + 1] }
        }
        return nil
    }
    #endif
}

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Only the installed app can do this.
struct NeedsApp: Error {}
