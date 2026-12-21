import CryptoKit
import Foundation
import UFB

/// Local owner intent is scoped to the launch destination and the reviewed message.
struct Approval {
    let endpoint: URL
    let directory: URL

    init?(arguments: [String: Any]) {
        guard let port = arguments["UFBPort"] as? String,
              let url = LocalTransport.endpoint(port: port),
              let path = arguments["UFBApprovalDirectory"] as? String, path.hasPrefix("/")
        else { return nil }
        endpoint = url
        directory = URL(fileURLWithPath: path, isDirectory: true)
    }

    func record(_ manifest: Manifest) throws {
        let failure = Problem("Sent, but Codex could not pick up the message. Check directory permissions and retry.")
        guard mkdir(directory.path, 0o700) == 0 || errno == EEXIST else { throw failure }
        let folder = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard folder >= 0 else { throw failure }
        defer { close(folder) }
        var info = stat()
        guard fstat(folder, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o7777 == 0o700
        else { throw failure }

        let digest = SHA256.hash(data: Data((manifest.message ?? "").utf8))
            .map { String(format: "%02x", $0) }.joined()
        let name = manifest.id.uuidString.lowercased() + ".sha256"
        // Publish a complete digest atomically, including when replaying a delivery.
        let temp = "." + UUID().uuidString
        let fd = openat(folder, temp, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw failure }
        defer {
            close(fd)
            unlinkat(folder, temp, 0)
        }
        guard fchmod(fd, 0o600) == 0,
              digest.withCString({ write(fd, $0, digest.utf8.count) }) == digest.utf8.count,
              renameat(folder, temp, folder, name) == 0 else { throw failure }
    }
}
