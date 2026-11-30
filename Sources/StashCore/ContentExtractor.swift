import AppKit
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers

public enum ExtractionResult: Equatable, Sendable {
    case captured(CapturedContent)
    case empty
    case imageTooLarge(byteCount: Int)
}

/// Decides which of the five categories a pasteboard belongs to.
///
/// Order: **file → color → plain text → image → formatted-text fallback**.
///
/// Plain text is read from `public.utf8-plain-text` *before* any HTML is touched.
/// Browsers, Slack, Notion and editors put `public.html` on the pasteboard for
/// essentially every copy, so checking HTML first funnelled almost the entire
/// history into a single "Rich Text" bucket. Formatting is now an attribute
/// (`CapturedContent.rtfData`) attached to a text item, never a category.
public enum ContentExtractor {
    public static let maxImageBytes = 32 * 1024 * 1024

    /// Converting HTML to RTF runs WebKit's parser on the main actor, inside the
    /// 0.2 s poll. Bounding the input keeps a large page copy from hitching the UI;
    /// past this size the item is still captured, just without its formatting.
    public static let maxHTMLConversionBytes = 256 * 1024

    /// RTF is parsed on the main actor too, at capture and again for the preview.
    /// Past this size the item is captured as plain text without its formatting.
    public static let maxRTFBytes = 2 * 1024 * 1024

    /// Either side, in pixels. Generous for any real screenshot or photo.
    public static let maxImagePixelDimension = 16_384
    /// Total pixels, about 400 MB decoded. Stops a tall-and-wide image that passes
    /// the per-side limit, such as 16384 × 16384.
    public static let maxImagePixelArea = 100_000_000
    /// Frames per image. A Retina copy is 2 (1x and 2x); more than this is not a
    /// clipboard image anyone meant to keep.
    public static let maxImageFrames = 8

    private static let log = Logger(subsystem: "com.debsnil.stash", category: "extraction")

    @MainActor
    public static func extract(
        from pasteboard: PasteboardReading,
        maxImageBytes: Int = ContentExtractor.maxImageBytes,
        maxImagePixelArea: Int = ContentExtractor.maxImagePixelArea
    ) -> ExtractionResult {
        // Files first: a Finder copy also puts the filename on as plain text, and the
        // file identity is the more useful of the two.
        let fileURLs = pasteboard.fileURLs()
        if !fileURLs.isEmpty {
            let paths = fileURLs.map(\.path)
            // Paths are stored one per line, so a name containing a line break would
            // replay as several files of the attacker's choosing. Not falling through
            // to text: that would record the same path as a string instead.
            guard !paths.contains(where: { $0.contains(where: \.isNewline) }) else {
                log.notice("Skipping a file copy whose path contains a line break")
                return .empty
            }
            return .captured(.file(paths: paths))
        }

        // A real NSColor on the pasteboard (color pickers, design tools).
        if let color = pasteboard.color(), let hex = hexString(from: color) {
            return .captured(.color(hex: hex))
        }

        if let raw = pasteboard.string(forType: .string),
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return .captured(classify(plainText: raw, pasteboard: pasteboard))
        }

        // Image — reached only when the pasteboard carries no plain text. HTML-only
        // image copies (which carry alt text, not real text) land here too.
        if let image = extractImage(from: pasteboard, maxImageBytes: maxImageBytes, maxPixelArea: maxImagePixelArea) {
            return image
        }

        // Last resort: a pasteboard with formatted text but no plain-text flavour.
        if let (plain, rtf) = formattedText(from: pasteboard) {
            return .captured(classify(plainText: plain, rtf: rtf))
        }

        return .empty
    }

    // MARK: - Classification

    @MainActor
    private static func classify(plainText: String, pasteboard: PasteboardReading) -> CapturedContent {
        classify(plainText: plainText, rtf: formattedText(from: pasteboard)?.rtf)
    }

    private static func classify(plainText: String, rtf: Data?) -> CapturedContent {
        let trimmed = plainText.trimmingCharacters(in: .whitespacesAndNewlines)

        if let hex = hexString(fromLiteral: trimmed) {
            return .color(hex: hex)
        }
        if isLink(trimmed) {
            return .link(trimmed, rtf: rtf)
        }
        return .text(plainText, rtf: rtf)
    }

    /// A single-token, single-line string that parses as a web or mail URL.
    /// Deliberately strict: a paragraph that happens to contain a link is still text.
    static func isLink(_ candidate: String) -> Bool {
        guard !candidate.isEmpty,
              candidate.count <= 2048,
              !candidate.contains(where: { $0 == " " || $0.isNewline })
        else { return false }

        guard let components = URLComponents(string: candidate) else { return false }

        if let scheme = components.scheme?.lowercased() {
            switch scheme {
            case "http", "https", "ftp", "ftps", "mailto":
                // `mailto:` has no host; the others must have one.
                return scheme == "mailto" ? !(components.path.isEmpty) : !(components.host?.isEmpty ?? true)
            default:
                return false
            }
        }

        // Scheme-less but clearly a host: `www.example.com`, `example.com/page`.
        let head = candidate.split(separator: "/", maxSplits: 1).first.map(String.init) ?? candidate
        guard head.contains("."), !head.hasPrefix("."), !head.hasSuffix(".") else { return false }
        let tld = head.split(separator: ".").last.map(String.init) ?? ""
        return tld.count >= 2 && tld.allSatisfy(\.isLetter)
    }

    /// `#RGB`, `#RRGGBB`, `#RRGGBBAA` (with or without the `#`), and nothing else.
    ///
    /// Without a `#`, the digits `0-9` are all valid hex, so a bare six-digit
    /// string is ambiguous: `428913` is both a legal colour and — far more
    /// often on a clipboard — a one-time passcode. OTPs are commonly 6 digits
    /// and 8-digit codes are not rare, which are exactly the accepted lengths.
    ///
    /// So a `#`-less candidate must contain at least one `a-f` digit to count
    /// as a colour. That keeps `abcdef` working (colours copied without the
    /// hash generally come from code, where letters are near-universal) while
    /// leaving all-numeric strings as text. The cost is that a bare
    /// all-numeric colour such as `112233` is treated as text; written with
    /// its `#` it is still recognised, as is any `NSColor` from a picker,
    /// which arrives through the pasteboard rather than as a string.
    static func hexString(fromLiteral candidate: String) -> String? {
        let hadHash = candidate.hasPrefix("#")
        var body = candidate
        if hadHash { body.removeFirst() }
        guard [3, 6, 8].contains(body.count),
              body.allSatisfy(\.isHexDigit)
        else { return nil }

        // Disambiguate bare literals from numbers (OTPs, PINs, IDs).
        if !hadHash, !body.contains(where: { $0.isHexDigit && !$0.isNumber }) {
            return nil
        }

        if body.count == 3 {
            body = body.map { "\($0)\($0)" }.joined()
        }
        return "#" + body.uppercased()
    }

    @MainActor
    private static func hexString(from color: NSColor) -> String? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        let r = Int((srgb.redComponent * 255).rounded())
        let g = Int((srgb.greenComponent * 255).rounded())
        let b = Int((srgb.blueComponent * 255).rounded())
        let a = Int((srgb.alphaComponent * 255).rounded())
        return a == 255
            ? String(format: "#%02X%02X%02X", r, g, b)
            : String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }

    // MARK: - Formatting

    /// The formatting flavour, if any. RTF is preferred because reading it costs
    /// nothing; HTML is converted only when it is small enough to be safe on the
    /// main actor (see `maxHTMLConversionBytes`).
    @MainActor
    private static func formattedText(from pasteboard: PasteboardReading) -> (plain: String, rtf: Data)? {
        if let rtf = pasteboard.data(forType: .rtf), rtf.count > maxRTFBytes {
            log.notice("Skipping RTF of \(rtf.count) bytes: over the formatting limit")
            return nil
        }
        if let rtf = pasteboard.data(forType: .rtf),
           let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil),
           !attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return (attributed.string, rtf)
        }

        guard let html = pasteboard.data(forType: .html) else { return nil }
        guard html.count <= maxHTMLConversionBytes else {
            log.notice("Skipping HTML→RTF conversion for \(html.count) bytes: over the conversion limit")
            return nil
        }

        guard let attributed = try? NSAttributedString(
            data: html,
            options: [.documentType: NSAttributedString.DocumentType.html,
                      .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil
        ),
            !attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let rtf = attributed.rtf(
                from: NSRange(location: 0, length: attributed.length),
                documentAttributes: [:]
            )
        else { return nil }

        return (attributed.string, rtf)
    }

    // MARK: - Images

    /// Image flavours, in preference order. All are read through ImageIO.
    private static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init("public.jpeg"), .init("public.heic"),
    ]

    /// An image flavour, validated from its headers before any pixel is decoded: a
    /// few KB of image data can declare a bitmap that takes gigabytes to decode.
    /// Every frame is checked — an `NSImage` with 1x and 2x representations
    /// serialises to a multi-frame TIFF — and their total area is capped. Data whose
    /// size cannot be read is never handed to a decoder. `nil` means the pasteboard
    /// carries no image at all.
    ///
    /// PNG is kept as-is. Anything else (TIFF is what screenshots and most apps put
    /// on the pasteboard) has its first frame decoded by the same validated
    /// `CGImageSource` and re-encoded once, so the store only ever holds PNGs.
    @MainActor
    private static func extractImage(
        from pasteboard: PasteboardReading,
        maxImageBytes: Int,
        maxPixelArea: Int
    ) -> ExtractionResult? {
        var sawImage = false
        for type in imageTypes {
            guard let data = pasteboard.data(forType: type) else { continue }
            sawImage = true
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let sizes = frameSizes(of: source)
            else { continue }   // unreadable: try the next flavour, never decode it

            // Check each side before multiplying: header sizes are attacker-controlled, and
            // two unchecked 32-bit sides overflow Int when multiplied, which traps. With
            // sides capped and frames capped the area sum cannot overflow.
            guard sizes.count <= maxImageFrames,
                  sizes.allSatisfy({ $0.width > 0 && $0.height > 0
                      && max($0.width, $0.height) <= maxImagePixelDimension }),
                  sizes.reduce(0, { $0 + $1.width * $1.height }) <= maxPixelArea
            else {
                log.notice("Skipping image of \(sizes.count) frame(s): over the size limit")
                return .imageTooLarge(byteCount: data.count)
            }
            return encodedImage(from: source, original: data, maxImageBytes: maxImageBytes)
        }
        if sawImage { log.notice("Skipping an image whose header could not be read") }
        return sawImage ? .empty : nil
    }

    /// Pixel size of every frame, from the headers alone. Nil if any is unreadable.
    private static func frameSizes(of source: CGImageSource) -> [(width: Int, height: Int)]? {
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        var sizes: [(width: Int, height: Int)] = []
        for index in 0..<count {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int
            else { return nil }
            sizes.append((width, height))
        }
        return sizes
    }

    private static func encodedImage(from source: CGImageSource, original data: Data, maxImageBytes: Int) -> ExtractionResult {
        let png: Data
        if CGImageSourceGetType(source) == UTType.png.identifier as CFString {
            png = data
        } else {
            let output = NSMutableData()
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let destination = CGImageDestinationCreateWithData(
                      output, UTType.png.identifier as CFString, 1, nil
                  )
            else { return .empty }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return .empty }
            png = output as Data
        }

        guard png.count <= maxImageBytes else {
            log.notice("Skipping image of \(png.count) bytes: exceeds per-item limit of \(maxImageBytes)")
            return .imageTooLarge(byteCount: png.count)
        }
        return .captured(.image(png: png))
    }
}
