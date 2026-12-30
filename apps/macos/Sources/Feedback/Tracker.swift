import AppKit
import DeviceCheck
@_spi(Apps) import UFB
@_spi(Apps) import UFBUI

/// The private tracker that this copy of the app sends to, if whoever installed it named one.
///
/// The app proves that it is genuine, so nobody signs in. The tracker has to accept this app.
struct Tracker: Sendable {
    /// Why the tracker got nothing. The draft can still change or go somewhere else.
    struct Refusal: LocalizedError {
        let errorDescription: String?
    }

    /// The part of the tracker for devices, which ends in a slash.
    let resource: URL
    private let access: Access
    private let direct: Connection

    /// - Parameters:
    ///   - service: Apple’s part. It can be missing at first, so this asks again each time.
    ///   - patience: How many seconds to wait for it.
    ///   - defaults: The settings’ suite, for tests.
    init?(_ address: String?, service: @escaping @Sendable () -> AppProof.Service? = { .system }, patience: Int = 20,
          connection: Connection = .direct, defaults: String? = nil) {
        guard let address, let url = URL(string: address), url.scheme == "https", url.host() != nil, url.user == nil,
              url.password == nil, url.query == nil, url.fragment == nil, url.path(percentEncoded: true).hasSuffix("/") else { return nil }
        resource = url
        direct = connection
        access = Access(defaults: defaults) {
            AppProof(resource: url, defaults: defaults, service: await Self.wait(patience, for: service), connection: connection)
        }
    }

    /// macOS can take about ten seconds to recognize a build that it has never run, such as after an update.
    private static func wait(_ seconds: Int, for service: @Sendable () -> AppProof.Service?) async -> AppProof.Service? {
        guard #available(macOS 27, *) else { return service() }
        for _ in 0..<seconds {
            if let found = service() { return found }
            try? await Task.sleep(for: .seconds(1))
        }
        return service()
    }

    /// What someone would type in To.
    var name: String { (resource.host() ?? "") + (resource.port.map { ":\($0)" } ?? "") }
    /// The key for what this Mac remembers about the tracker.
    var place: String { "https://" + name }
    /// Whether the tracker last said that this Mac belongs to an account.
    var linked: Bool { access.linked }

    func owns(_ url: URL) -> Bool { Site.covers(resource, url) }

    /// Reaches the tracker as this Mac, and everywhere else as nobody.
    var connection: Connection {
        Connection { [self] request in
            guard let url = request.url, owns(url) else { return try await direct.perform(request) }
            var request = request
            request.setValue("Bearer " + (try await access.token()), forHTTPHeaderField: "Authorization")
            let answer = try await direct.perform(request)
            if answer.1.statusCode == 401 { await access.forget() }
            return answer
        }
    }

    /// Ask for the page where someone signs in and says that this Mac is theirs.
    func linkPage() async throws -> URL {
        struct Answer: Decodable { let url: URL }
        var request = URLRequest(url: resource.appending(path: "link"))
        request.httpMethod = "POST"
        let (data, response) = try await connection.perform(request)
        guard response.statusCode == 200, let page = try? JSONDecoder().decode(Answer.self, from: data).url,
              page.scheme == "https", page.host() == resource.host(), page.port == resource.port
        else { throw Refusal(errorDescription: "The tracker can’t link this Mac to an account.") }
        return page
    }

    /// Find out whether this Mac belongs to an account now.
    func checkLink() async {
        await access.forget()
        _ = try? await access.token()
    }

    private actor Access {
        private static let linkedName = "trackerLinked"
        private let proof: @Sendable () async -> AppProof
        private let defaults: String?
        private var latest: AppProof.Token?
        private var opening: Task<AppProof.Token, Error>?

        init(defaults: String?, proof: @escaping @Sendable () async -> AppProof) {
            self.defaults = defaults
            self.proof = proof
        }

        nonisolated var linked: Bool { store.bool(forKey: Self.linkedName) }
        nonisolated private var store: UserDefaults { defaults.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

        func forget() { latest = nil }

        func token() async throws -> String {
            if let latest, latest.expires.timeIntervalSinceNow > 60 { return latest.access }
            // Two keys for one Mac would split its reports.
            let task = opening ?? Task { try await proof().token() }
            opening = task
            defer { opening = nil }
            do {
                let token = try await task.value
                latest = token
                store.set(token.person != nil, forKey: Self.linkedName)
                return token.access
            } catch AppProof.Failure.unsupported {
                throw Refusal(errorDescription: "This copy of the app can’t prove itself to the tracker. That takes macOS 27 and a signed build. If the app just updated, try again in a minute.")
            } catch let refusal as RefusedReport where (400..<500).contains(refusal.status) {
                throw Refusal(errorDescription: "The tracker doesn’t accept this copy of the app.")
            } catch is DCError {
                throw Refusal(errorDescription: "Apple couldn’t confirm this copy of the app. Try again later.")
            }
        }
    }
}

extension DestinationPlugin {
    static func tracker(_ tracker: Tracker) -> DestinationPlugin {
        DestinationPlugin(id: DestinationIcon.household.rawValue, name: DestinationIcon.household.name, scheme: "https",
                          patterns: [tracker.name]) { _ in [] }
    }
}

extension Composer {
    func configure(_ tracker: Tracker) {
        self.tracker = tracker
        if !hasDraft { usesTracker = true }
    }

    /// Whether this app can read a sent report again.
    func follows(_ address: URL) -> Bool { LocalReceiver.isLocal(address) || tracker?.owns(address) == true || GitHubIssues.owns(address) }

    /// The tracker learns which Mac this is, or whose.
    var trackerSender: Sender.Known? {
        guard let tracker, receiver == tracker.resource else { return nil }
        return tracker.linked ? Sender.Known(name: "Your account", icon: Sender.account) : Sender.Known(name: "This Mac", icon: "desktopcomputer")
    }

    var canLink: Bool { trackerSender != nil && tracker?.linked == false }

    /// Open the page where the person says that this Mac is theirs.
    func link() async {
        guard let tracker, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            NSWorkspace.shared.open(try await tracker.linkPage())
            linking = true
            status = ""
        } catch { status = explain(error) ?? "Couldn’t reach the tracker." }
    }

    /// Look for the result when the person comes back.
    func finishLinking() async {
        guard linking, let tracker else { return }
        await tracker.checkLink()
        if tracker.linked { linking = false }
        objectWillChange.send()
    }
}
