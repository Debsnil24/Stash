import Foundation

public enum ItemKind: String, Codable, CaseIterable, Sendable {
    case text
    case richText
    case image

    public var displayName: String {
        switch self {
        case .text: "Text"
        case .richText: "Rich Text"
        case .image: "Image"
        }
    }
}
