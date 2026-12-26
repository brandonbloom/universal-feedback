#if canImport(DeviceCheck)
import CryptoKit
import DeviceCheck
import Foundation

/// Proves to a receiver that this is a genuine copy of your app, so that nobody has to sign in.
///
/// It uses Apple's App Attest, as `apple-app-attest` in
/// [the identity spec](https://ufb.brandonbloom.name/identity.html) describes. The receiver has to know your app.
/// It learns which device a report came from, not who held it.
///
///     let proof = AppProof(resource: URL(string: "https://feedback.example.org/device/")!)
///     let delivery = try await proof.connection().send(report, to: destination)
///
/// A Mac needs macOS 27, and only an app itself can do this, not an extension or a command-line tool.
public struct AppProof: Sendable {
    /// Apple's part, or a stand-in for tests.
    public struct Service: Sendable {
        let generateKey: @Sendable () async throws -> String
        let attest, sign: @Sendable (_ key: String, _ hash: Data) async throws -> Data

        public init(generateKey: @escaping @Sendable () async throws -> String,
                    attest: @escaping @Sendable (_ key: String, _ hash: Data) async throws -> Data,
                    sign: @escaping @Sendable (_ key: String, _ hash: Data) async throws -> Data) {
            self.generateKey = generateKey
            self.attest = attest
            self.sign = sign
        }

        /// Nil where the system can't do it, such as in the simulator.
        public static var system: Service? {
            guard DCAppAttestService.shared.isSupported else { return nil }
            return Service(generateKey: { try await DCAppAttestService.shared.generateKey() },
                           attest: { try await DCAppAttestService.shared.attestKey($0, clientDataHash: $1) },
                           sign: { try await DCAppAttestService.shared.generateAssertion($0, clientDataHash: $1) })
        }
    }

    /// Access for a short while.
    public struct Token: Sendable {
        public let access: String
        public let expires: Date
        /// The receiver's name for this device.
        public let reporter: String
        /// Whose device this is, once someone has linked it to their account.
        public let person: String?
    }

    /// Why a device couldn't be confirmed.
    public enum Failure: LocalizedError, Equatable {
        /// This system can't prove it, such as an older one or the simulator.
        case unsupported
        /// Apple couldn't confirm the app.
        case unconfirmed

        public var errorDescription: String? {
            switch self {
            case .unsupported: "This device can’t confirm the app."
            case .unconfirmed: "Apple couldn’t confirm this copy of the app."
            }
        }
    }

    let resource: URL
    let keyName: String
    let defaults: String?
    let service: Service?
    let direct: Connection

    /// - Parameters:
    ///   - resource: The address from the site's description, which ends in a slash. The token goes nowhere else.
    ///   - keyName: Where the key's name is kept in the app's settings. The system keeps the key itself,
    ///     and forgets it when the app is removed.
    ///   - defaults: The settings' suite, or nil for the app's own.
    public init(resource: URL, keyName: String = "UFBDeviceKey", defaults: String? = nil,
                service: Service? = .system, connection: Connection = .direct) {
        self.resource = resource
        self.keyName = keyName
        self.defaults = defaults
        self.service = service
        direct = connection
    }

    /// Get access for a short while. The first time, this makes a key and has Apple confirm it.
    /// Don't call it twice at once, because two keys for one device would split its reports.
    ///
    /// Throws ``RefusedReport`` if the receiver says no, and ``Failure`` or Apple's `DCError` if there is no proof.
    public func token() async throws -> Token {
        guard let service else { throw Failure.unsupported }
        let store = defaults.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        if let key = store.string(forKey: keyName) {
            do { return try await start(key, service)
            } catch let error as DCError where [.invalidKey, .invalidInput].contains(error.code) { // Restored from a backup.
            } catch let error as RefusedReport where error.status == 404 {} // Removed at the receiver.
            store.removeObject(forKey: keyName)
        }
        let key = try await service.generateKey()
        let challenge = try await challenge()
        _ = try await prove("keys", key: key, challenge: challenge, proof: service.attest(key, hash(challenge)))
        store.set(key, forKey: keyName)
        return try await start(key, service)
    }

    /// Connect with a new token, which goes only to addresses under `resource`.
    public func connection(progress: (@Sendable (_ sent: Int, _ total: Int) -> Void)? = nil) async throws -> Connection {
        let token = try await token()
        let next = progress.map(Connection.direct(progress:)) ?? direct
        return Connection { [resource] request in
            var request = request
            if let url = request.url, covers(resource, url) {
                request.setValue("Bearer " + token.access, forHTTPHeaderField: "Authorization")
            }
            return try await next.perform(request)
        }
    }

    private func start(_ key: String, _ service: Service) async throws -> Token {
        struct Answer: Decodable { let access_token, token_type, reporter: String; let expires_in: Double; let person: String? }
        let challenge = try await challenge()
        let data = try await prove("token", key: key, challenge: challenge, proof: service.sign(key, hash(challenge)))
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        // Nothing here may add to the header.
        guard answer.token_type.lowercased() == "bearer", answer.expires_in > 0, !answer.access_token.isEmpty,
              answer.access_token.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7f }) else { throw Failure.unconfirmed }
        return Token(access: answer.access_token, expires: Date().addingTimeInterval(answer.expires_in),
                     reporter: answer.reporter, person: answer.person)
    }

    private func challenge() async throws -> String {
        struct Answer: Decodable { let challenge: String }
        return try JSONDecoder().decode(Answer.self, from: await direct.request("GET", address("challenge"))).challenge
    }

    private func prove(_ path: String, key: String, challenge: String, proof: Data) async throws -> Data {
        let body = try JSONEncoder().encode(["key": key, "challenge": challenge, "proof": proof.base64EncodedString()])
        return try await direct.request("POST", address(path), type: "application/json", body: body)
    }

    private func address(_ path: String) throws -> URL { try checkAddress(resource.appendingPathComponent(path)) }

    private func hash(_ challenge: String) -> Data { Data(SHA256.hash(data: Data(challenge.utf8))) }
}
#endif
