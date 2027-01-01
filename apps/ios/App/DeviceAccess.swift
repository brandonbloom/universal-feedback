import DeviceCheck
import Foundation
import UFB

/// Proves to a private tracker that this is a genuine copy of the app, so nobody has to sign in.
struct DeviceAccess {
    private let tracker: Tracker
    private let proof: AppProof
    private let store: UserDefaults
    /// Whether the tracker last said that this device is linked to an account.
    var linked: Bool { store.bool(forKey: tracker.linkedName) }

    /// `defaults` names other settings, for tests.
    init(_ tracker: Tracker, service: AppProof.Service, connection: Connection = .direct, defaults: String? = nil) {
        self.tracker = tracker
        proof = AppProof(resource: tracker.device, keyName: tracker.keyName, defaults: defaults, service: service, connection: connection)
        store = defaults.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// Get access for a short while. The first time, this makes a key and has Apple confirm it.
    func open() async throws -> TrackerAccount {
        let token = try await proof.token()
        guard let access = TrackerAccess(tracker, deviceToken: token.access, seconds: token.expires.timeIntervalSinceNow),
              Tracker.validReporter(token.reporter), token.person.map(Tracker.validReporter) ?? true
        else { throw Issue.unconfirmed }
        store.set(token.person != nil, forKey: tracker.linkedName)
        return TrackerAccount(access: access, reporter: token.reporter, person: token.person)
    }

    /// Whether trying again won't help, so the person has to sign in instead.
    static func isFinal(_ error: Error) -> Bool {
        if let error = error as? DCError { return error.code == .featureUnsupported }
        guard let status = (error as? RefusedReport)?.status else { return false }
        return Tracker.isLoginStatus(status)
    }
}
