import Foundation
import UFB

extension Report {
    func archive() throws -> Data {
        try manifest.archive(parts: Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0.bytes) }))
    }
}
