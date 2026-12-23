import CUFB
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// The lowercase hexadecimal SHA-256 that a report lists for a file that follows.
func digest(_ data: Data) -> String { sha256(data).map { String(format: "%02x", $0) }.joined() }

func sha256(_ data: Data) -> [UInt8] {
    #if canImport(CryptoKit)
    Array(SHA256.hash(data: data))
    #elseif os(Linux)
    var hash = [UInt8](repeating: 0, count: 32)
    guard data.withUnsafeBytes({ ufb_sha256($0.baseAddress, $0.count, &hash) }) != 0 else { return [] }
    return hash
    #endif
}
