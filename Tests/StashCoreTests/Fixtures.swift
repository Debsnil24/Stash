import AppKit
import Foundation

enum Fixtures {
    /// A real, decodable 1x1 PNG.
    static let onePixelPNG: Data = makePNG(width: 1, height: 1, red: 1, green: 0, blue: 0)
    /// A different real PNG, so its hash differs from `onePixelPNG`.
    static let anotherPNG: Data = makePNG(width: 2, height: 2, red: 0, green: 0, blue: 1)

    static let sampleRTFPlainText = "Hello rich world"

    static let sampleRTF: Data = {
        let attributed = NSAttributedString(
            string: sampleRTFPlainText,
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]
        )
        return attributed.rtf(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [:]
        )!
    }()

    static func makePNG(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> Data {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor(red: red, green: green, blue: blue, alpha: 1).drawSwatch(
            in: NSRect(x: 0, y: 0, width: width, height: height)
        )
        image.unlockFocus()
        let tiff = image.tiffRepresentation!
        let rep = NSBitmapImageRep(data: tiff)!
        return rep.representation(using: .png, properties: [:])!
    }

    /// A unique empty directory under the system temp dir. Caller deletes it.
    static func temporaryDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appending(path: "StashTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
