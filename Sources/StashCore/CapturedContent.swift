import Foundation

/// What the extractor produces and the Store consumes. Pure value type: no AppKit,
/// no database, hashable by content so dedupe is decided before anything is written.
public struct CapturedContent: Equatable, Sendable {
    public enum Payload: Equatable, Sendable {
        case text(String)
        case richText(rtf: Data, plain: String)
        case image(png: Data)
    }

    public let payload: Payload
    public let contentHash: String

    private init(payload: Payload, contentHash: String) {
        self.payload = payload
        self.contentHash = contentHash
    }

    public static func text(_ value: String) -> CapturedContent {
        CapturedContent(payload: .text(value), contentHash: ContentHasher.hash(value))
    }

    /// Rich text hashes on the RTF bytes: two snippets with identical plain text but
    /// different formatting are genuinely different clipboard items.
    public static func richText(rtf: Data, plain: String) -> CapturedContent {
        CapturedContent(payload: .richText(rtf: rtf, plain: plain), contentHash: ContentHasher.hash(rtf))
    }

    public static func image(png: Data) -> CapturedContent {
        CapturedContent(payload: .image(png: png), contentHash: ContentHasher.hash(png))
    }

    public var kind: ItemKind {
        switch payload {
        case .text: .text
        case .richText: .richText
        case .image: .image
        }
    }

    /// Text used for search and for the row preview. Images have none.
    public var previewText: String? {
        switch payload {
        case .text(let value): value
        case .richText(_, let plain): plain
        case .image: nil
        }
    }
}
