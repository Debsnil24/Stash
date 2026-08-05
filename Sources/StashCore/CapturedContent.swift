import Foundation

/// What the extractor produces and the Store consumes. Pure value type: no AppKit,
/// no database, hashable by content so dedupe is decided before anything is written.
public struct CapturedContent: Equatable, Sendable {
    public enum Payload: Equatable, Sendable {
        /// `rtf` is the formatting carried alongside the text, when the source offered
        /// any. It never changes the category — a bolded sentence is still Text.
        case text(String, rtf: Data?)
        case link(String, rtf: Data?)
        case image(png: Data)
        /// Absolute file paths, in pasteboard order.
        case file(paths: [String])
        /// `#RRGGBB` or `#RRGGBBAA`, uppercase.
        case color(hex: String)
    }

    public let payload: Payload
    public let contentHash: String

    private init(payload: Payload, contentHash: String) {
        self.payload = payload
        self.contentHash = contentHash
    }

    /// Text hashes on the plain string, never on the RTF bytes. HTML→RTF conversion
    /// is not byte-stable across copies of the same selection, so hashing the RTF
    /// produced duplicate rows for content the user considers identical.
    public static func text(_ value: String, rtf: Data? = nil) -> CapturedContent {
        CapturedContent(payload: .text(value, rtf: rtf), contentHash: ContentHasher.hash("text:" + value))
    }

    public static func link(_ url: String, rtf: Data? = nil) -> CapturedContent {
        CapturedContent(payload: .link(url, rtf: rtf), contentHash: ContentHasher.hash("link:" + url))
    }

    public static func image(png: Data) -> CapturedContent {
        CapturedContent(payload: .image(png: png), contentHash: ContentHasher.hash(png))
    }

    public static func file(paths: [String]) -> CapturedContent {
        CapturedContent(
            payload: .file(paths: paths),
            contentHash: ContentHasher.hash("file:" + paths.joined(separator: "\n"))
        )
    }

    public static func color(hex: String) -> CapturedContent {
        let normalized = hex.uppercased()
        return CapturedContent(payload: .color(hex: normalized), contentHash: ContentHasher.hash("color:" + normalized))
    }

    public var kind: ItemKind {
        switch payload {
        case .text: .text
        case .link: .link
        case .image: .image
        case .file: .file
        case .color: .color
        }
    }

    /// Formatting attached to a text or link item, if the source provided any.
    public var rtfData: Data? {
        switch payload {
        case .text(_, let rtf), .link(_, let rtf): rtf
        case .image, .file, .color: nil
        }
    }

    /// The string persisted in `ClipboardItem.text`. Drives search and the row preview.
    /// Images have none — their bytes live in the `ImageStore`.
    public var previewText: String? {
        switch payload {
        case .text(let value, _): value
        case .link(let url, _): url
        case .image: nil
        case .file(let paths): paths.joined(separator: "\n")
        case .color(let hex): hex
        }
    }
}
