#if canImport(DeviceCheck)
import CryptoKit
import DeviceCheck
import XCTest
@testable import UFB

final class AppProofTests: XCTestCase {
    private let resource = URL(string: "https://feedback.example.org/device/")!

    override func setUp() { UserDefaults(suiteName: "AppProofTests")!.removePersistentDomain(forName: "AppProofTests") }
    override func tearDown() { setUp() }

    /// A receiver that knows some keys, and Apple’s service on one device.
    private actor Receiver {
        var known: Set<String> = [], lost: Set<String> = []
        private(set) var requests: [URLRequest] = []
        private(set) var made = 0
        func forget() { known = [] }
        func loseKeys() { lost = known }
        func makeKey() -> String { made += 1; return "key\(made)" }
        func sign(_ key: String, _ hash: Data) throws -> Data {
            if lost.contains(key) { throw DCError(.invalidKey) }
            return hash
        }

        func reply(to request: URLRequest) throws -> (Data, HTTPURLResponse) {
            requests.append(request)
            func answer(_ value: [String: Any], _ status: Int = 200) throws -> (Data, HTTPURLResponse) {
                (try JSONSerialization.data(withJSONObject: value),
                 HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            switch request.url!.path {
            case "/device/challenge": return try answer(["challenge": "words"])
            case "/device/keys", "/device/token":
                let sent = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
                XCTAssertEqual(sent["proof"], Data(SHA256.hash(data: Data("words".utf8))).base64EncodedString())
                let key = try XCTUnwrap(sent["key"])
                if request.url!.path == "/device/keys" { known.insert(key); return try answer([:]) }
                guard known.contains(key) else { return try answer([:], 404) }
                return try answer(["access_token": "some.token", "token_type": "Bearer", "expires_in": 900, "reporter": "device"])
            default: return try answer(["ref": "Feedback #45"])
            }
        }
    }

    private func proof(_ receiver: Receiver) -> AppProof {
        AppProof(resource: resource, defaults: "AppProofTests",
                 service: .init(generateKey: { await receiver.makeKey() }, attest: { try await receiver.sign($0, $1) },
                                sign: { try await receiver.sign($0, $1) }),
                 connection: Connection { try await receiver.reply(to: $0) })
    }

    func testAReportGoesWithATokenThatStaysThere() async throws {
        let receiver = Receiver()
        let connection = try await proof(receiver).connection()
        let sent = try await connection.send(Report(message: "Hello"), to: .init(url: resource.appendingPathComponent("feedback")))
        XCTAssertEqual(sent.ref, "Feedback #45")
        _ = try await connection.perform(URLRequest(url: URL(string: "https://feedback.example.org/other")!))
        let requests = await receiver.requests
        XCTAssertEqual(requests.map { $0.url!.path }, ["/device/challenge", "/device/keys", "/device/challenge", "/device/token",
                                                       "/device/feedback", "/other"])
        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Authorization") }, [nil, nil, nil, nil, "Bearer some.token", nil])
    }

    func testTheKeyIsKeptUntilItIsLost() async throws {
        let receiver = Receiver()
        for made in [1, 1] {
            _ = try await proof(receiver).token()
            let count = await receiver.made
            XCTAssertEqual(count, made)
        }
        await receiver.forget()
        _ = try await proof(receiver).token()
        await receiver.loseKeys()
        _ = try await proof(receiver).token()
        let count = await receiver.made
        XCTAssertEqual(count, 3)
    }

    func testAnUnsupportedSystemSaysSo() async throws {
        do {
            _ = try await AppProof(resource: resource, service: nil).connection()
            XCTFail("Connected")
        } catch { XCTAssertEqual(error as? AppProof.Failure, .unsupported) }
    }
}
#endif
