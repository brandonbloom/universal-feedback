// Local evidence filter. The only successful output is one flattened PNG.
// Vision is heuristic: a successful pass is not proof that an image is safe.
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
import CoreML

private func withhold() -> Never { exit(1) }

private func inputImage() throws -> CGImage {
    let limit = 16 << 20
    var data = Data()
    while let bytes = try FileHandle.standardInput.read(upToCount: min(65536, limit + 1 - data.count)),
          !bytes.isEmpty {
        data.append(bytes)
        guard data.count <= limit else { withhold() }
    }
    guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) || data.starts(with: [255, 216, 255]),
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) == 1,
          let type = CGImageSourceGetType(source) as String?,
          (type == UTType.png.identifier && data.suffix(8).elementsEqual([73, 69, 78, 68, 174, 66, 96, 130])) ||
          (type == UTType.jpeg.identifier && data.suffix(2).elementsEqual([255, 217])),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          (1...8192).contains(width), (1...8192).contains(height), width * height <= 24_000_000,
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true
          ] as CFDictionary), CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { withhold() }
    return image
}

private func canvas(_ width: Int, _ height: Int) -> CGContext {
    guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { withhold() }
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context
}

private func matches(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}

// Vision can return Cyrillic or Greek letters for Latin ones that look the same.
// macOS 27.3 reads "API key" that way. These are escaped because they look identical.
private let lookalikes: [Character: Character] = [
    "\u{0430}": "a", "\u{0432}": "b", "\u{0441}": "c", "\u{0501}": "d", "\u{0435}": "e", "\u{0451}": "e",
    "\u{04BB}": "h", "\u{043D}": "h", "\u{0456}": "i", "\u{0457}": "i", "\u{0458}": "j", "\u{043A}": "k",
    "\u{04CF}": "l", "\u{043C}": "m", "\u{043E}": "o", "\u{0440}": "p", "\u{051B}": "q", "\u{0455}": "s",
    "\u{0442}": "t", "\u{0475}": "v", "\u{051D}": "w", "\u{0445}": "x", "\u{0443}": "y", "\u{04AF}": "y",
    "\u{03B1}": "a", "\u{03B2}": "b", "\u{03B5}": "e", "\u{03B7}": "h", "\u{03B9}": "i", "\u{03BA}": "k",
    "\u{03BC}": "m", "\u{03BD}": "n", "\u{03BF}": "o", "\u{03C1}": "p", "\u{03C4}": "t", "\u{03C5}": "y",
    "\u{03C7}": "x", "\u{03B6}": "z"
]

// Return the number of extra rows to hide. Labels and values often appear
// in separate controls or wrap, and Vision may split a row into many boxes.
private func spill(_ value: String) -> Int? {
    let text = String(value.precomposedStringWithCompatibilityMapping.lowercased().map { lookalikes[$0] ?? $0 })
    let compact = text.filter { $0.isLetter || $0.isNumber }
    if compact.contains("privatekey") || compact.contains("seedphrase") ||
        compact.contains("recoveryphrase") || compact.contains("recoverycodes") { withhold() }
    let labels = ["pwd", "password", "passwd", "passphrase", "passcode", "secret", "apikey", "accesskey",
                  "token", "bearer", "authorization", "credential", "cookie", "sessionid", "sessionkey", "clientid", "accesscode",
                  "verificationcode", "onetimecode", "securitycode", "socialsecurity",
                  "creditcard", "cardnumber", "bankaccount", "accountnumber",
                  "dateofbirth", "birthdate", "fullname", "firstname", "lastname", "username",
                  "postalcode", "zipcode", "phone", "mobile", "address", "email", "passport",
                  "driverlicense", "driverslicense", "patient", "medicalrecord", "iban", "securityanswer", "routingnumber", "taxid"]
    if labels.contains(where: compact.contains) ||
        matches(text, #"\b(keys?|ssn|pin|cvv|cvc|otp|dob|iban|auth|pwd|tel|e-mail|name|login|2fa|mfa)\b"#) {
        return 2
    }
    if text.contains("@") || matches(text, #"\b\w+\s*\[?at\]?\s*\w+\s*\.\s*[a-z]{2,}\b"#) ||
        matches(text, #"(?:\d[\s()+.\-:/]*){7,}|\b\d{1,3}(?:\.\d{1,3}){3}\b"#) ||
        matches(text, #"\b\d+\s+.{1,60}\b(street|st|road|rd|ave|avenue|lane|ln|drive|dr|blvd|way|court|ct|place|pl)\b"#) ||
        matches(text, #"[\\/](users|home)[\\/]|https?://\S*[?@]|\b(gh[pousr]_|github_pat_|sk[-_]|xox[baprs]-|AKIA|ASIA|eyJ)"#) ||
        matches(text, #"[a-z0-9_+/=\-]{18,}|(?=[a-z0-9_-]*\d)(?=[a-z0-9_-]*[a-z])[a-z0-9_-]{12,}"#) {
        return 0
    }
    return nil
}

private func inspect(_ image: CGImage, masking context: CGContext) throws {
    let text = VNRecognizeTextRequest()
    text.recognitionLevel = .accurate
    text.usesLanguageCorrection = false
    text.minimumTextHeight = 0.001
    let codes = VNDetectBarcodesRequest()
    let faces = VNDetectFaceRectanglesRequest()
    // Hosted macOS runners lack a hardware GPU and Neural Engine.
    if #available(macOS 14, *), ProcessInfo.processInfo.environment["UFB_TEST_CPU"] == "1" {
        for request in [text, codes, faces] as [VNRequest] {
            for (stage, devices) in try request.supportedComputeStageDevices {
                for case .cpu(let cpu) in devices {
                    request.setComputeDevice(.cpu(cpu), for: stage)
                }
            }
        }
    }
    try VNImageRequestHandler(cgImage: image).perform([text, codes, faces])
    guard let lines = text.results, !lines.isEmpty, let symbols = codes.results, let portraits = faces.results
    else { withhold() }

    func pixels(_ box: CGRect) -> CGRect {
        guard !box.isEmpty, box.minX.isFinite, box.minY.isFinite, box.maxX.isFinite, box.maxY.isFinite
        else { withhold() }
        return VNImageRectForNormalizedRect(box, image.width, image.height)
    }
    context.setFillColor(gray: 0, alpha: 1)
    context.setShouldAntialias(false)
    for box in symbols.map(\.boundingBox) + portraits.map(\.boundingBox) {
        let rect = pixels(box)
        context.fill(rect.insetBy(dx: -max(12, rect.width * 0.25), dy: -max(12, rect.height * 0.4)).integral)
    }

    var readable = false
    for line in lines {
        let box = pixels(line.boundingBox)
        let candidates = line.topCandidates(3)
        guard let first = candidates.first, !first.string.isEmpty else { withhold() }
        let confident = first.confidence >= 0.5
        if confident && first.string.contains(where: \.isLetter) { readable = true }
        let spillover = candidates.compactMap { spill($0.string) }.max()
        guard !confident || spillover != nil else { continue }
        let margin = max(8, box.height * 0.55)
        let below = CGFloat(spillover ?? 0) * max(24, box.height * 1.7)
        context.fill(CGRect(x: 0, y: box.minY - margin - below, width: CGFloat(image.width),
                            height: box.height + margin * 2 + below).integral)
    }
    if !readable { withhold() }
}

private func scrub() throws {
    let input = try inputImage()
    let surface = canvas(input.width, input.height)
    surface.draw(input, in: CGRect(x: 0, y: 0, width: input.width, height: input.height))
    guard let flattened = surface.makeImage() else { withhold() }
    try inspect(flattened, masking: surface)
    guard let masked = surface.makeImage() else { withhold() }
    let scale = min(1, 1600 / CGFloat(max(input.width, input.height)))
    let width = max(1, Int(CGFloat(input.width) * scale))
    let height = max(1, Int(CGFloat(input.height) * scale))
    let output = canvas(width, height)
    output.interpolationQuality = .high
    output.draw(masked, in: CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    guard let result = output.makeImage(),
          let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { withhold() }
    CGImageDestinationAddImage(destination, result, nil)
    guard CGImageDestinationFinalize(destination), data.length > 0, data.length <= 8 << 20 else { withhold() }
    try FileHandle.standardOutput.write(contentsOf: data as Data)
}

do { try scrub() } catch { withhold() }
