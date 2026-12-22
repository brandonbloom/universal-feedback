import Foundation

/// A screening result without matched text. An empty flag list does not imply safety.
public struct PrivacyCheck: Codable, Sendable {
    /// The manifest, an attachment or a follow-up note.
    public let location: String
    /// One-based position for attachments and notes.
    public let index: Int?
    /// Pending, unchecked or screened.
    public let status: String
    /// Categories of potential disclosures.
    public let flags: [String]
}

extension Manifest {
    /// Screen metadata and supplied UTF-8 text locally without changing the report.
    ///
    /// Missing files remain pending. Binary files and files above 1 MiB need manual review.
    public func review(parts: [UUID: Data] = [:]) throws -> [PrivacyCheck] {
        try validate()
        guard Set(parts.keys).isSubset(of: artifacts.map(\.id)) else { throw FeedbackError.invalid }
        var fields = [message, subject, app, reportingApp, reportingAppVersion, component, traceId].compactMap { $0 }
        for artifact in artifacts {
            fields += [artifact.name, artifact.mediaType, artifact.profile, artifact.source].compactMap { $0 }
        }
        var checks = [PrivacyCheck(location: "manifest", index: nil, status: "screened",
                                   flags: privateDetails(fields.joined(separator: "\n")))]
        for (i, artifact) in artifacts.enumerated() {
            var status = "pending"
            var flags: [String] = []
            if let bytes = parts[artifact.id] {
                try artifact.verify(bytes)
                status = "unchecked"
                let type = artifact.mediaType
                if type.hasPrefix("text/") || type == "application/json" || type.hasSuffix("+json"),
                   bytes.count <= 1 << 20, !bytes.contains(0), let text = String(data: bytes, encoding: .utf8) {
                    status = "screened"
                    flags = privateDetails(text)
                }
            }
            checks.append(PrivacyCheck(location: "attachment", index: i + 1, status: status, flags: flags))
        }
        return checks
    }
}
