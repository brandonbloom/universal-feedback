import Foundation
import zlib

// Stored ZIP only. Draft limits fit ZIP32 and all member names are ASCII.
extension Report {
    func archive() throws -> Data {
        var output = Data()
        var directory = Data()
        func entry(_ path: String, _ bytes: Data) {
            let offset = UInt32(output.count)
            let name = Data(path.utf8)
            let size = UInt32(bytes.count)
            let checksum = bytes.withUnsafeBytes {
                UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, size))
            }
            // Version needed, flags, method, DOS time and date (1980-01-01).
            var header = Data([20, 0, 0, 0, 0, 0, 0, 0, 33, 0])
            header.writeLE(checksum)
            header.writeLE(size)
            header.writeLE(size)
            header.writeLE(UInt16(name.count))
            header.writeLE(UInt16(0))

            output.append(contentsOf: [0x50, 0x4b, 3, 4])
            output.append(header)
            output.append(name)
            output.append(bytes)

            directory.append(contentsOf: [0x50, 0x4b, 1, 2, 20, 0])
            directory.append(header)
            directory.append(Data(count: 10))
            directory.writeLE(offset)
            directory.append(name)
        }
        try entry("manifest.json", JSONEncoder().encode(manifest))
        for file in files { entry("artifacts/" + file.id.uuidString.lowercased(), file.bytes) }
        let start = UInt32(output.count)
        output.append(directory)
        output.append(contentsOf: [0x50, 0x4b, 5, 6, 0, 0, 0, 0])
        let count = UInt16(files.count + 1)
        output.writeLE(count)
        output.writeLE(count)
        output.writeLE(UInt32(directory.count))
        output.writeLE(start)
        output.writeLE(UInt16(0))
        return output
    }
}

private extension Data {
    mutating func writeLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
