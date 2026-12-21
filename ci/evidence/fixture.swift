// Synthetic pixels only. Coordinates use the Core Graphics bottom-left origin.
import AppKit
import CoreImage
import CoreText
import UniformTypeIdentifiers

let mode = CommandLine.arguments[1]
let check = mode == "check"
let w = check ? 1600 : 2000
let h = check ? 1280 : 1600
let surface = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let bounds = CGRect(x: 0, y: 0, width: w, height: h)
let metadata = "synthetic-private-metadata"
if check {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard data.range(of: Data(metadata.utf8)) == nil,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetType(source) as String? == UTType.png.identifier,
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == w, image.height == h else { exit(2) }
    surface.draw(image, in: bounds)
    func black(_ x: Int, _ y: Int) -> Bool {
        let pixel = surface.data!.assumingMemoryBound(to: UInt8.self) + ((h - 1 - y) * w + x) * 4
        return pixel[0] < 8 && pixel[1] < 8 && pixel[2] < 8
    }
    for baseline in [1260, 1090, 920, 750, 680, 480, 320] {
        for y in (baseline + 2)...(baseline + 26) {
            guard (4..<(w - 4)).allSatisfy({ black($0, y * 4 / 5) }) else {
                print("Unmasked row at fixture baseline \(baseline)")
                exit(3)
            }
        }
    }
    guard (30..<185).allSatisfy({ y in (1300..<1450).allSatisfy { black($0, y) } })
    else { print("Barcode was visible"); exit(4) }
    guard !black(40, 1170),
          (70..<550).contains(where: { black($0, 1170) })
    else { print("Safe heading missing"); exit(5) }
    exit(0)
}

surface.setFillColor(gray: 1, alpha: 1)
surface.fill(bounds)
func label(_ text: String, _ y: Int) {
    let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 44),
                                                .foregroundColor: NSColor.black]
    surface.textPosition = CGPoint(x: 90, y: y)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: style)), surface)
}

if mode != "blank" {
    label("Recent feedback", 1450)
    label("Bearer abcdefghijklmnop", 1260)
    label("tester@example.invalid", 1090)
    label("+1 (202) 555-0100", 920)
    label("API key", 750)
    label("synthetic value", 680)
    label("0123456789abcdef0123456789abcdef", 480)
    label("123 Example Street", 320)
    if mode == "key" { label("BEGIN PRIVATE KEY", 120) }
    let filter = CIFilter(name: "CIQRCodeGenerator")!
    filter.setValue(Data("synthetic-only".utf8), forKey: "inputMessage")
    let code = filter.outputImage!
    guard let qr = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(code, from: code.extent) else { exit(7) }
    surface.interpolationQuality = .none
    surface.draw(qr, in: CGRect(x: 1600, y: 20, width: 240, height: 240))
}
let bytes = NSMutableData()
let format = mode == "jpeg" ? UTType.jpeg : .png
let output = CGImageDestinationCreateWithData(bytes, format.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(output, surface.makeImage()!, [
    kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: metadata]
] as CFDictionary)
guard CGImageDestinationFinalize(output), (bytes as Data).range(of: Data(metadata.utf8)) != nil else { exit(6) }
try FileHandle.standardOutput.write(contentsOf: bytes as Data)
