import Foundation

extension DestinationPlugin {
    public static let github = Self(id: "github", name: "GitHub Issues", scheme: "ufb+github", patterns: [
        "owner/repo", "github.com/owner/repo", "https://github.com/owner/repo",
        "github.com/owner/repo/issues", "github.com/owner/repo/pull/123",
        "github.com/owner/repo/tree/main", "github.com/owner/repo/blob/main/README.md",
        "github.com/owner/repo/releases", "github.com/owner/repo/commit/…",
        "github.com/owner/repo/discussions", "github.com/owner/repo/actions",
        "ufb+github://github.com/owner/repo",
    ]) { address in
        guard let repository = githubRepository(address),
              let url = URL(string: "ufb+github://github.com/" + repository) else { return [] }
        return [(repository, url)]
    }

    static let reservedGitHubOwners: Set = [
        "about", "apps", "collections", "enterprise", "explore", "features", "login", "marketplace",
        "notifications", "organizations", "orgs", "search", "settings", "sponsors", "topics", "users",
    ]

    // Read the original path before URL parsing can erase traversal or decode separators.
    private static func githubRepository(_ address: String) -> String? {
        guard address.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
        let canonical = "ufb+github://github.com/"
        let lower = address.lowercased()
        let path: Substring
        let web: Bool
        if lower.hasPrefix(canonical) {
            guard !address.hasSuffix("/") else { return nil }
            path = address.dropFirst(canonical.count)
            web = false
        } else if let prefix = ["https://github.com/", "github.com/"].first(where: { lower.hasPrefix($0) }) {
            path = address.dropFirst(prefix.count).prefix { $0 != "?" && $0 != "#" }
            web = true
        } else {
            path = address[...]
            web = false
        }
        var parts = path.split(separator: "/", omittingEmptySubsequences: false)
        if parts.last == "" { parts.removeLast() }
        guard parts.count >= 2 else { return nil }
        let owner = String(parts[0]), repo = String(parts[1])
        guard owner.range(of: #"\A[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?\z"#, options: .regularExpression) != nil,
              !reservedGitHubOwners.contains(owner.lowercased()),
              repo.range(of: #"\A[A-Za-z0-9_.-]{1,100}\z"#, options: .regularExpression) != nil,
              repo != ".", repo != "..", !repo.lowercased().hasSuffix(".git") else { return nil }
        if parts.count > 2 {
            guard web, ["issues", "pull", "tree", "blob", "releases", "commit", "discussions", "actions"].contains(parts[2]) else { return nil }
            for part in parts.dropFirst(3) {
                guard let value = part.removingPercentEncoding, !value.isEmpty,
                      value != ".", value != "..", !value.contains("/"), !value.contains("\\"),
                      value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else { return nil }
            }
        }
        return "\(owner)/\(repo)".lowercased()
    }
}
