import Foundation

/// The visible categories. `richText` is deliberately absent: formatting is an
/// *attribute* of a text item (`ClipboardItem.rtfData`), not a category of its own.
/// Rows written by earlier builds with `kindRaw == "richText"` decode to `.text`
/// via the `ItemKind(rawValue:) ?? .text` fallback in `ClipboardItem.kind`, and
/// keep their RTF. No schema migration is required.
public enum ItemKind: String, Codable, CaseIterable, Sendable {
    case text
    case link
    case image
    case file
    case color

    public var displayName: String {
        switch self {
        case .text: "Text"
        case .link: "Links"
        case .image: "Images"
        case .file: "Files"
        case .color: "Colors"
        }
    }

    public var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }
}
