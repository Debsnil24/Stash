import AppKit
import Foundation
import os

public enum ExtractionResult: Equatable, Sendable {
    case captured(CapturedContent)
    case empty
    case imageTooLarge(byteCount: Int)
}

/// Reads the richest usable representation off a pasteboard.
/// Preference order is image -> RTF -> plain text.
public enum ContentExtractor {
    public static let maxImageBytes = 32 * 1024 * 1024

    private static let log = Logger(subsystem: "com.debsnil.stash", category: "extraction")

    @MainActor
    public static func extract(
        from pasteboard: PasteboardReading,
        maxImageBytes: Int = ContentExtractor.maxImageBytes
    ) -> ExtractionResult {
        if let png = pngData(from: pasteboard) {
            guard png.count <= maxImageBytes else {
                log.notice("Skipping image of \(png.count) bytes: exceeds per-item limit of \(maxImageBytes)")
                return .imageTooLarge(byteCount: png.count)
            }
            return .captured(.image(png: png))
        }

        if let rtf = pasteboard.data(forType: .rtf),
           let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil),
           !attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .captured(.richText(rtf: rtf, plain: attributed.string))
        }

        // Browsers often offer HTML but no RTF. Convert once, so `.richText` stays a
        // single shape and pasting into Notes or Word still keeps formatting.
        if let html = pasteboard.data(forType: .html),
           let attributed = try? NSAttributedString(
               data: html,
               options: [.documentType: NSAttributedString.DocumentType.html,
                         .characterEncoding: String.Encoding.utf8.rawValue],
               documentAttributes: nil
           ),
           !attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let rtf = attributed.rtf(
               from: NSRange(location: 0, length: attributed.length),
               documentAttributes: [:]
           ) {
            return .captured(.richText(rtf: rtf, plain: attributed.string))
        }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .captured(.text(text))
        }

        return .empty
    }

    /// PNG is taken as-is. TIFF (what screenshots and most apps put on the pasteboard)
    /// is re-encoded once, so the store only ever holds PNGs.
    @MainActor
    private static func pngData(from pasteboard: PasteboardReading) -> Data? {
        // PNG — take as-is.
        if let png = pasteboard.data(forType: .png) {
            return png
        }

        // TIFF — screenshots (⌘⇧4) and most apps put image data here.
        // NSBitmapImageRep alone can fail on certain TIFF variants, so we also try NSImage.
        if let tiff = pasteboard.data(forType: .tiff) {
            if let rep = NSBitmapImageRep(data: tiff),
               let pngData = rep.representation(using: .png, properties: [:]) {
                return pngData
            }
            if let nsImage = NSImage(data: tiff),
               let tiffData = nsImage.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiffData),
               let pngData = rep.representation(using: .png, properties: [:]) {
                return pngData
            }
        }

        return nil
    }
}
