import Foundation
import ImageIO

/// Photos can hold the place they were taken, which the picture itself doesn’t show.
enum PhotoLocation {
    static func note(_ files: [Attachment]) -> String? {
        let located = files.filter { isIncluded(in: $0.bytes) }
        guard let first = located.first else { return nil }
        return located.count == 1 ? "\(first.info.name) includes where it was taken."
            : "\(located.count) photos include where they were taken."
    }

    static func isIncluded(in bytes: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let place = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] else { return false }
        return place[kCGImagePropertyGPSLatitude] != nil
    }
}
