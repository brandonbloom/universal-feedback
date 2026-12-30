import Foundation
import UFBCommands

/// Starts the app, or runs one of the `ufb` commands without a window.
///
/// macOS lets only an app prove itself to a tracker, so `ufb` hands some commands over to this executable.
/// They leave the composer’s drafts and history alone.
@main
enum Launch {
    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard UFBCommand.accepts(arguments) else { return FeedbackApp.main() }
        Task { await UFBCommand.run(arguments, as: .app) }
        dispatchMain()
    }
}

extension CommandHost {
    /// This app, which trackers can know.
    static var app: CommandHost {
        CommandHost(via: ReportingApp.current.via, preset: chosenPlace ?? installedPlace(), proves: { Tracker($0)?.connection })
    }
}
