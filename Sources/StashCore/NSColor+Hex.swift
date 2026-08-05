import AppKit
import Foundation

public extension NSColor {
    /// Parses `#RRGGBB` or `#RRGGBBAA` (the two forms `ContentExtractor` stores).
    /// Returns nil for anything else, so a malformed row degrades to plain text
    /// rather than pasting a wrong colour.
    convenience init?(hexString: String) {
        var body = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("#") { body.removeFirst() }
        guard body.count == 6 || body.count == 8,
              let value = UInt32(body, radix: 16)
        else { return nil }

        let hasAlpha = body.count == 8
        let shift = hasAlpha ? 8 : 0
        let red = CGFloat((value >> (16 + shift)) & 0xFF) / 255
        let green = CGFloat((value >> (8 + shift)) & 0xFF) / 255
        let blue = CGFloat((value >> shift) & 0xFF) / 255
        let alpha = hasAlpha ? CGFloat(value & 0xFF) / 255 : 1

        self.init(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }
}
