import Foundation
@_spi(Apps) import UFBUI

/// Becomes true once the app has stayed idle for a while.
struct QuietPeriod {
    static let seconds: TimeInterval = 30
    private var since: Date?

    mutating func check(idle: Bool, now: Date = Date()) -> Bool {
        guard idle else {
            since = nil
            return false
        }
        let start = since ?? now
        since = start
        return now.timeIntervalSince(start) >= Self.seconds
    }
}

extension Composer {
    var hasDraft: Bool {
        report != nil || draft.title?.value != nil || !draft.message.isEmpty || !draft.files.isEmpty || draft.app != nil
    }

    var canRestartForUpdate: Bool {
        !busy && !capture.active && !needsSave && (!hasDraft || library != nil)
    }
}
