import CUFB
import Foundation

extension Manifest {
    /// Encode a complete stored ZIP after verifying the exact set of evidence bytes.
    ///
    /// Keys are artifact IDs. Save the returned data with a .ufb extension.
    /// The archive is unencrypted and assembled in memory.
    public func archive(parts: [UUID: Data] = [:]) throws -> Data {
        let json = try validatedJSON()
        guard parts.count == artifacts.count else { throw FeedbackError.invalid }
        var zip = StoredZIP()
        zip.add("manifest.json", json)
        for artifact in artifacts {
            guard let bytes = parts[artifact.id] else { throw FeedbackError.invalid }
            try artifact.verify(bytes)
            zip.add("artifacts/" + artifact.id.uuidString.lowercased(), bytes)
        }
        return zip.finish()
    }
}

// The validated inventory fits classic ZIP (17 short ASCII paths, under 129 MiB).
private struct StoredZIP {
    private var body = Data()
    private var directory = Data()
    private var count: UInt16 = 0

    mutating func add(_ path: String, _ data: Data) {
        let offset = UInt32(body.count)
        let crc = data.withUnsafeBytes { ufb_crc32($0.baseAddress, $0.count) }
        let size = UInt32(data.count)
        var header = Data()
        // ZIP 2.0, no flags, stored, midnight on 1980-01-01.
        header.words(20, 0, 0, 0, 33)
        header.dwords(crc, size, size)
        header.words(UInt16(path.utf8.count), 0)

        body.dwords(0x04034b50)
        body.append(header)
        body.append(contentsOf: path.utf8)
        body.append(data)

        directory.dwords(0x02014b50)
        directory.words(20)
        directory.append(header)
        directory.words(0, 0, 0)
        directory.dwords(0, offset)
        directory.append(contentsOf: path.utf8)
        count += 1
    }

    mutating func finish() -> Data {
        let offset = UInt32(body.count)
        body.append(directory)
        body.dwords(0x06054b50)
        body.words(0, 0, count, count)
        body.dwords(UInt32(directory.count), offset)
        body.words(0)
        return body
    }
}

private extension Data {
    mutating func words(_ values: UInt16...) {
        for value in values {
            Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
        }
    }

    mutating func dwords(_ values: UInt32...) {
        for value in values {
            Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
        }
    }
}
