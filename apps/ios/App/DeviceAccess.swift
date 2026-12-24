import CryptoKit
import DeviceCheck
import Foundation
import UFB

/// Apple's App Attest, or a stand-in for tests.
struct AppAttest: Sendable {
    var generateKey: @Sendable () async throws -> String
    /// Ask Apple to confirm that a new key belongs to a genuine copy of this app.
    var attest: @Sendable (_ key: String, _ hash: Data) async throws -> Data
    var sign: @Sendable (_ key: String, _ hash: Data) async throws -> Data

    /// Nil where the system can't do it, such as in the simulator.
    static var system: AppAttest? {
        guard DCAppAttestService.shared.isSupported else { return nil }
        return AppAttest(
            generateKey: { try await DCAppAttestService.shared.generateKey() },
            attest: { try await DCAppAttestService.shared.attestKey($0, clientDataHash: $1) },
            sign: { try await DCAppAttestService.shared.generateAssertion($0, clientDataHash: $1) })
    }
}

/// Proves to the household tracker that this is a genuine copy of the app, so nobody has to sign in.
/// This is `apple-app-attest` in the identity spec.
struct DeviceAccess {
    struct Refusal: Error { let status: Int }
    static let keyName = "householdDeviceKey"
    /// Whether the tracker last said that this device is linked to an account.
    static let linkedName = "householdDeviceLinked"
    let attest: AppAttest
    var connection = Connection.direct
    /// The system forgets the key when the app is removed, and so does this.
    var store = UserDefaults.standard

    /// Get access for a short while. The first time, this makes a key and has Apple confirm it.
    func open() async throws -> HouseholdAccount {
        if let key = store.string(forKey: Self.keyName) {
            do { return try await start(key) }
            catch let error as DCError where [.invalidKey, .invalidInput].contains(error.code) {} // Restored from a backup.
            catch let error as Refusal where error.status == 404 {} // Removed at the tracker.
            store.removeObject(forKey: Self.keyName)
        }
        let key = try await attest.generateKey()
        let challenge = try await challenge()
        try await prove("keys", key: key, challenge: challenge, proof: attest.attest(key, hash(challenge)))
        store.set(key, forKey: Self.keyName)
        return try await start(key)
    }

    private func start(_ key: String) async throws -> HouseholdAccount {
        struct Token: Decodable { let access_token, token_type, reporter: String; let expires_in: Double; let person: String? }
        let challenge = try await challenge()
        let answer = try await prove("token", key: key, challenge: challenge, proof: attest.sign(key, hash(challenge)))
        let token = try JSONDecoder().decode(Token.self, from: answer)
        guard token.token_type.lowercased() == "bearer",
              let access = HouseholdAccess(deviceToken: token.access_token, seconds: token.expires_in),
              Household.validReporter(token.reporter), token.person.map(Household.validReporter) ?? true
        else { throw Issue.unconfirmed }
        store.set(token.person != nil, forKey: Self.linkedName)
        return HouseholdAccount(access: access, reporter: token.reporter, person: token.person)
    }

    private func challenge() async throws -> String {
        struct Challenge: Decodable { let challenge: String }
        let answer = try await perform(URLRequest(url: Self.address("challenge")))
        return try JSONDecoder().decode(Challenge.self, from: answer).challenge
    }

    @discardableResult
    private func prove(_ path: String, key: String, challenge: String, proof: Data) async throws -> Data {
        var request = URLRequest(url: Self.address(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            ["key": key, "challenge": challenge, "proof": proof.base64EncodedString()])
        return try await perform(request)
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await connection.perform(request)
        guard (200..<300).contains(response.statusCode) else {
            throw Refusal(status: response.statusCode)
        }
        return data
    }

    private func hash(_ challenge: String) -> Data { Data(SHA256.hash(data: Data(challenge.utf8))) }

    static func address(_ path: String) -> URL { Household.origin.appending(path: "device/" + path) }

    /// Whether trying again won't help, so the person has to sign in instead.
    static func isFinal(_ error: Error) -> Bool {
        if let error = error as? DCError { return error.code == .featureUnsupported }
        guard let status = (error as? Refusal)?.status else { return false }
        return Household.isLoginStatus(status)
    }
}
