import Foundation
import Security
import SwiftUI
import UFB

extension ClientApp {
    /// `site/oauth-client.json` says the same to login services.
    static let ufb = ClientApp(name: "UFB", address: URL(string: "https://ufb.brandonbloom.name/oauth-client.json"),
                               redirect: URL(string: "com.fulbloom.ufb:/signed-in")!)
}

/// Where sign-ins are kept. Tests keep them in memory.
struct SignInVault {
    var load: () -> [SignIn]
    var save: (SignIn) throws -> Void
    var delete: (UUID) -> Void

    static let keychain = SignInVault(
        load: {
            var query = item()
            query[kSecMatchLimit] = kSecMatchLimitAll
            query[kSecReturnData] = true
            var found: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return [] }
            return (found as? [Data] ?? []).compactMap { try? JSONDecoder().decode(SignIn.self, from: $0) }
        },
        save: { signIn in
            let data = [kSecValueData: try JSONEncoder().encode(signIn)] as CFDictionary
            var status = SecItemUpdate(item(signIn.id) as CFDictionary, data)
            if status == errSecItemNotFound {
                var new = item(signIn.id)
                new[kSecValueData] = try JSONEncoder().encode(signIn)
                new[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(new as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw Issue.keychain }
        },
        delete: { SecItemDelete(item($0) as CFDictionary) })

    private static func item(_ id: UUID? = nil) -> [CFString: Any] {
        var item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.fulbloom.ufb.sign-in"]
        if let id { item[kSecAttrAccount] = id.uuidString }
        return item
    }
}

/// The accounts this person signed in to, one for each receiver. No receiver hears about another.
@MainActor @Observable final class SignIns {
    static let shared: SignIns = {
        #if DEBUG
        if Samples.requested { return SignIns(vault: Samples.vault, connection: Samples.connection) }
        #endif
        return SignIns()
    }()
    private(set) var all: [SignIn]
    private let vault: SignInVault
    private let connection: Connection
    private var renewing: [UUID: Task<SignIn, Error>] = [:]

    init(vault: SignInVault = .keychain, connection: Connection = .direct) {
        self.vault = vault
        self.connection = connection
        all = vault.load()
    }

    /// The sign-in for an address. Receivers that share a host each have their own path, so the longest one wins.
    func find(for address: URL) -> SignIn? {
        all.filter { $0.covers(address) }.max { $0.resource.path.count < $1.resource.path.count }
    }

    func add(_ signIn: SignIn) throws {
        try vault.save(signIn)
        let old = all.filter { $0.resource == signIn.resource && $0.id != signIn.id }
        for other in old { signOut(other.id) }
        all.removeAll { $0.id == signIn.id }
        all.append(signIn)
    }

    func name(_ id: UUID, person: String?) {
        guard let person, let index = all.firstIndex(where: { $0.id == id }), all[index].person != person else { return }
        all[index].person = person
        try? vault.save(all[index])
    }

    /// The sign-in, renewed first if it is about to end.
    func current(_ id: UUID, renewing always: Bool = false) async throws -> SignIn {
        guard let signIn = all.first(where: { $0.id == id }) else { throw SignInError.ended }
        guard always || signIn.expires(within: 60) else { return signIn }
        // A service may accept each renewal only once.
        let task = renewing[id] ?? Task { try await signIn.renewed(using: connection) }
        renewing[id] = task
        defer { renewing[id] = nil }
        do {
            var result = try await task.value
            // The person may have signed out meanwhile.
            guard let index = all.firstIndex(where: { $0.id == id }) else { throw SignInError.ended }
            result.person = all[index].person
            all[index] = result
            try vault.save(result)
            return result
        } catch SignInError.ended {
            forget(id)
            throw SignInError.ended
        }
    }

    func signOut(_ id: UUID) {
        guard let signIn = all.first(where: { $0.id == id }) else { return }
        forget(id)
        Task { await signIn.revoke(using: connection) }
    }

    private func forget(_ id: UUID) {
        vault.delete(id)
        all.removeAll { $0.id == id }
    }
}

/// A login that the person asked for, before it opens.
struct SignInOffer: Identifiable {
    let id = UUID()
    let service: LoginService
    let place: String
    let why: String?

    var message: String {
        [why, "You’ll sign in at \(service.host) in your browser. Nothing in your draft is sent."]
            .compactMap { $0 }.joined(separator: "\n\n")
    }
}

/// Every sign-in on this device, and a way to end each one.
struct SignInList: View {
    let signIns: SignIns
    let signedOut: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(signIns.all) { signIn in
                let host = signIn.resource.host() ?? ""
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: signIn.person ?? host)
                        if signIn.person != nil { Text(verbatim: host).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    Button("Sign Out", role: .destructive) {
                        signIns.signOut(signIn.id)
                        signedOut()
                        if signIns.all.isEmpty { dismiss() }
                    }.buttonStyle(.borderless)
                }
            }
            .navigationTitle("Accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}
