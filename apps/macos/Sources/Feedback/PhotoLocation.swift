import CryptoKit
import Foundation
import ImageIO

/// Where a photo was taken, as the camera wrote it into the file.
enum PhotoLocation {
    struct Failure: LocalizedError {
        let name: String
        var errorDescription: String? { "Couldn’t remove the location from \(name). Remove the picture, or keep its location." }
    }

    @MainActor private static var known: [UUID: Bool] = [:]

    /// The bytes of a file never change for a given ID, so each one is read once.
    @MainActor static func isIn(_ file: some DraftFile) -> Bool {
        if let known = known[file.id] { return known }
        let found = file.info.mediaType.hasPrefix("image/") && isIn(file.bytes)
        known[file.id] = found
        return found
    }

    static func isIn(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return (0..<CGImageSourceGetCount(source)).contains { index in
            if let all = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
               let place = all[kCGImagePropertyGPSDictionary] as? [CFString: Any],
               place[kCGImagePropertyGPSLatitude] != nil || place[kCGImagePropertyGPSLongitude] != nil { return true }
            guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) else { return false }
            return CGImageMetadataCopyTagWithPath(metadata, nil, "exif:GPSLatitude" as CFString) != nil
        }
    }

    /// The same picture without its location. The pixels stay as they are where the format allows it.
    static func removed(from file: some DraftFile) throws -> (info: FileInfo, bytes: Data) {
        let failure = Failure(name: file.info.name)
        guard let source = CGImageSourceCreateWithData(file.bytes as CFData, nil),
              let type = CGImageSourceGetType(source) else { throw failure }
        func write(_ fill: (CGImageDestination) -> Bool) -> Data? {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, type, CGImageSourceGetCount(source), nil),
                  fill(destination), data.length > 0, !isIn(data as Data) else { return nil }
            return data as Data
        }
        let copy = write {
            CGImageDestinationCopyImageSource($0, source, [kCGImageMetadataShouldExcludeGPS: true] as CFDictionary, nil)
        } ?? write {
            for index in 0..<CGImageSourceGetCount(source) {
                CGImageDestinationAddImageFromSource($0, source, index, [
                    kCGImagePropertyGPSDictionary: kCFNull as Any, kCGImageDestinationLossyCompressionQuality: 0.95
                ] as [CFString: Any] as CFDictionary)
            }
            return CGImageDestinationFinalize($0)
        }
        guard let copy else { throw failure }
        // The same photo always becomes the same file, so sending again is safe.
        return (FileInfo(id: UUID(from: "without location \(file.id)"), name: file.info.name,
                         mediaType: file.info.mediaType, data: copy), copy)
    }
}

extension UUID {
    /// The same text always gives the same ID.
    init(from text: String) {
        var bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        self = bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

extension MessageDraft {
    /// Use another file wherever the message and comments have this one.
    mutating func refer(to new: UUID, insteadOf old: UUID) {
        message = message.replacingOccurrences(of: "artifacts/\(old.uuidString.lowercased())", with: "artifacts/\(new.uuidString.lowercased())")
        guard notes.contains(where: { $0.file == old }) else { return }
        notes = notes.map { note in
            note.file != old ? note : FileNote(id: note.id, file: new, comment: note.comment, x: note.x, y: note.y,
                                               startMS: note.startMS, endMS: note.endMS)
        }
    }
}

#if DEBUG && os(macOS)
/// A made-up photo that says it was taken in the middle of the ocean.
func samplePhoto(name: String = "Photo.jpg", rows: Int = 4) -> Evidence {
    let source = CGImageSourceCreateWithData(sampleScreenshot(rows: rows) as CFData, nil)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
    let place: [CFString: Any] = [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N",
                                  kCGImagePropertyGPSLongitude: 40.25, kCGImagePropertyGPSLongitudeRef: "W"]
    CGImageDestinationAddImageFromSource(destination, source, 0, [kCGImagePropertyGPSDictionary: place] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return Evidence(info: FileInfo(name: name, mediaType: "image/jpeg", data: data as Data), bytes: data as Data)
}
#endif
