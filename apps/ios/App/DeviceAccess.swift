import DeviceCheck
import Foundation
import UFB

/// Proves to the household tracker that this is a genuine copy of the app, so nobody has to sign in.
struct DeviceAccess {
    static let keyName = "householdDeviceKey"
    /// Whether the tracker last said that this device is linked to an account.
    static let linkedName = "householdDeviceLinked"
    private let proof: AppProof
    let store: UserDefaults

    /// `defaults` names other settings, for tests.
    init(service: AppProof.Service, connection: Connection = .direct, defaults: String? = nil) {
        proof = AppProof(resource: Self.address(""), keyName: Self.keyName, defaults: defaults, service: service, connection: connection)
        store = defaults.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// Get access for a short while. The first time, this makes a key and has Apple confirm it.
    func open() async throws -> HouseholdAccount {
        let token = try await proof.token()
        guard let access = HouseholdAccess(deviceToken: token.access, seconds: token.expires.timeIntervalSinceNow),
              Household.validReporter(token.reporter), token.person.map(Household.validReporter) ?? true
        else { throw Issue.unconfirmed }
        store.set(token.person != nil, forKey: Self.linkedName)
        return HouseholdAccount(access: access, reporter: token.reporter, person: token.person)
    }

    static func address(_ path: String) -> URL { Household.origin.appending(path: "device/" + path) }

    /// Whether trying again won't help, so the person has to sign in instead.
    static func isFinal(_ error: Error) -> Bool {
        if let error = error as? DCError { return error.code == .featureUnsupported }
        guard let status = (error as? RefusedReport)?.status else { return false }
        return Household.isLoginStatus(status)
    }
}
