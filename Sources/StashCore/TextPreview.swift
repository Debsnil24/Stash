import AppKit
import Foundation

/// Bounds how much of an item's text ever reaches the UI.
///
/// A clipboard manager must be able to *store* a whole copied file — that is the
/// point of it — but it must never hand the whole thing to SwiftUI. `Text` measures
/// every character it is given, `lineLimit` truncates display and not measurement,
/// and nested stack layouts re-measure as they negotiate size. One 300,000-character
/// item was enough to peg the main thread at 100% forever, from launch, with the
/// panel never opened.
///
/// The rule here is: bound *before* transforming. `prefix` then `replacingOccurrences`
/// costs O(limit); the other order costs O(text) and allocates a fresh copy of the
/// whole string on every render pass.
public enum TextPreview {
    /// Enough to fill the two lines a row displays.
    public static let rowLimit = 200
    /// Enough to read and scroll in the preview pane without measuring a novel.
    public static let detailLimit = 20_000

    /// A single line for a row: bounded, newlines collapsed, trimmed.
    public static func singleLine(_ text: String, limit: Int = rowLimit) -> String {
        String(text.prefix(limit))
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public struct Bounded: Equatable, Sendable {
        public let text: String
        public let isTruncated: Bool
        /// Only counted when the text is actually too long, so the common case never
        /// pays for a full pass over the string.
        public let fullCount: Int?

        public init(text: String, isTruncated: Bool, fullCount: Int?) {
            self.text = text
            self.isTruncated = isTruncated
            self.fullCount = fullCount
        }
    }

    /// The preview pane's slice. The stored item is untouched — a truncated preview
    /// still pastes in full.
    public static func bounded(_ text: String, limit: Int = detailLimit) -> Bounded {
        // O(limit), not O(text): asking `text.count > limit` would walk the whole
        // string on every render. Landing exactly on `endIndex` means the text is
        // exactly `limit` long and nothing was cut off.
        guard let cut = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex),
              cut < text.endIndex
        else {
            return Bounded(text: text, isTruncated: false, fullCount: nil)
        }
        return Bounded(text: String(text[..<cut]), isTruncated: true, fullCount: text.count)
    }

    /// The preview pane's slice of a formatted item: the same bound as `bounded`,
    /// with links removed. A styled snippet copied from anywhere can carry links
    /// whose text says one thing and whose target is another; the preview is for
    /// reading, so nothing in it should be clickable.
    public static func formatted(rtf: Data, limit: Int = detailLimit) -> (text: NSAttributedString, isTruncated: Bool)? {
        guard let parsed = NSAttributedString(rtf: rtf, documentAttributes: nil) else { return nil }
        let isTruncated = parsed.length > limit
        let bounded = NSMutableAttributedString(
            attributedString: isTruncated
                ? parsed.attributedSubstring(from: NSRange(location: 0, length: limit))
                : parsed
        )
        bounded.removeAttribute(.link, range: NSRange(location: 0, length: bounded.length))
        return (bounded, isTruncated)
    }
}
