import CUFB
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

private let maxBytes = 128 << 20
private let zeroID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

func validText(_ value: String, limit: Int = 128) -> Bool {
    value.unicodeScalars.count <= limit && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

private func hex(_ value: String, length: Int) -> Bool {
    value.utf8.count == length && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}

extension Artifact {
    static func digest(_ data: Data) -> String {
        #if canImport(CryptoKit)
        let hash = SHA256.hash(data: data)
        #elseif os(Linux)
        var hash = [UInt8](repeating: 0, count: 32)
        guard data.withUnsafeBytes({ ufb_sha256($0.baseAddress, $0.count, &hash) }) != 0 else { return "" }
        #endif
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    func validateMetadata() throws {
        guard id != zeroID, validText(name), validText(profile), source.map({ validText($0) }) ?? true,
              mediaType.utf8.count <= 128,
              mediaType.range(of: #"\A[a-z0-9.+-]+/[a-z0-9.+-]+\z"#, options: .regularExpression) != nil,
              (1...maxBytes).contains(size), hex(sha256, length: 64)
        else { throw FeedbackError.invalid }
    }

    /// Check metadata, byte count and SHA-256 before using local or downloaded evidence.
    public func verify(_ data: Data) throws {
        try validateMetadata()
        guard data.count == size, Self.digest(data) == sha256 else { throw FeedbackError.integrity }
    }
}

extension Manifest {
    /// Check version, content, field limits, inventory and encoded JSON size.
    public func validate() throws {
        _ = try validatedJSON()
    }

    func validatedJSON() throws -> Data {
        guard schema == Self.schemaID, id != zeroID, artifacts.count <= 16,
              message.map({ validText($0, limit: 16384) }) ?? !artifacts.isEmpty,
              (reportingApp == nil) == (reportingAppVersion == nil),
              [subject, reportingApp, reportingAppVersion].compactMap({ $0 }).allSatisfy({
                  validText($0, limit: 120) && !$0.utf8.contains(10) && !$0.utf8.contains(13)
              }),
              subjectSource == nil || (subjectSource == "generated" && subject != nil),
              [app, component].compactMap({ $0 }).allSatisfy({ validText($0) }),
              traceId.map({ hex($0, length: 32) }) ?? true
        else { throw FeedbackError.invalid }
        var ids = Set<UUID>()
        var remaining = maxBytes
        for artifact in artifacts {
            try artifact.validateMetadata()
            guard ids.insert(artifact.id).inserted, artifact.size <= remaining else { throw FeedbackError.invalid }
            remaining -= artifact.size
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = try encoder.encode(self)
        guard json.count <= 128 << 10 else { throw FeedbackError.invalid }
        return json
    }
}
