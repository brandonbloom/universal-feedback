import Foundation

extension Manifest {
    // Only artifact records may be nested. Use JSON quoting for each YAML scalar.
    private func archiveManifest() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        var text = ""
        func field(_ key: String, _ value: String?) throws {
            guard let value else { return }
            let quoted = String(decoding: try encoder.encode(value), as: UTF8.self)
                .replacingOccurrences(of: "\u{85}", with: "\\u0085")
                .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            text += "\(key): \(quoted)\n"
        }
        try field("$schema", schema)
        try field("id", id.uuidString.lowercased())
        try field("message", message)
        try field("subject", subject)
        try field("subjectSource", subjectSource)
        try field("app", app)
        try field("reportingApp", reportingApp)
        try field("reportingAppVersion", reportingAppVersion)
        try field("component", component)
        try field("traceId", traceId)
        text += artifacts.isEmpty ? "artifacts: []\n" : "artifacts:\n"
        for item in artifacts {
            try field("  - id", item.id.uuidString.lowercased())
            try field("    name", item.name)
            try field("    mediaType", item.mediaType)
            text += "    size: \(item.size)\n"
            try field("    sha256", item.sha256)
            try field("    profile", item.profile)
            try field("    source", item.source)
        }
        guard text.utf8.count <= 128 << 10 else { throw FeedbackError.invalid }
        return Data(text.utf8)
    }

    /// Encode a complete stored ZIP after verifying the exact set of evidence bytes.
    ///
    /// Keys are artifact IDs. Save the returned data with a .ufb extension.
    /// The archive is unencrypted and assembled in memory.
    public func archive(parts: [UUID: Data] = [:]) throws -> Data {
        let yaml = try archiveManifest()
        guard parts.count == artifacts.count else { throw FeedbackError.invalid }
        var zip = StoredZIP()
        zip.add("feedback.yaml", yaml)
        for artifact in artifacts {
            guard let bytes = parts[artifact.id] else { throw FeedbackError.invalid }
            try artifact.verify(bytes)
            zip.add("artifacts/" + artifact.id.uuidString.lowercased(), bytes)
        }
        return zip.finish()
    }
}
