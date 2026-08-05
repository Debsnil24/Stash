import Foundation

/// What a multi-item paste should put on the pasteboard.
///
/// Kept separate from the writing so the rules — ordering, what joins, what gets
/// dropped — are a pure function over the selection and can be tested without a
/// pasteboard, a window or an image on disk.
public struct MultiPastePlan: Equatable, Sendable {
    public enum Payload: Equatable, Sendable {
        case text(String)
        /// Absolute paths, in paste order. Written as one pasteboard item each.
        case files([String])
        /// Nothing in the selection can be combined — currently only when every
        /// selected item is an image.
        case nothing
    }

    public let payload: Payload
    /// Images in the selection, which have no text to contribute to a joined block.
    /// Reported rather than dropped silently: pasting fewer items than were selected
    /// should never be invisible.
    public let skippedImageCount: Int

    public init(payload: Payload, skippedImageCount: Int) {
        self.payload = payload
        self.skippedImageCount = skippedImageCount
    }
}

@MainActor
public enum PasteComposer {
    public static let defaultSeparator = "\n"

    /// Items paste in the order they were originally copied — oldest first — which is
    /// the reverse of how the panel lists them. Assembling a snippet from parts
    /// gathered in sequence is the common case, and newest-first would invert it.
    public static func pasteOrder(_ items: [ClipboardItem]) -> [ClipboardItem] {
        items.enumerated()
            .sorted { left, right in
                if left.element.lastCopiedAt != right.element.lastCopiedAt {
                    return left.element.lastCopiedAt < right.element.lastCopiedAt
                }
                // Stable for identical timestamps: keep the on-screen relationship.
                return left.offset > right.offset
            }
            .map(\.element)
    }

    public static func plan(
        for items: [ClipboardItem],
        separator: String = defaultSeparator
    ) -> MultiPastePlan {
        let ordered = pasteOrder(items)

        // Files keep their identity: several file rows paste as several file URLs, the
        // way a multi-file copy in Finder does.
        if !ordered.isEmpty, ordered.allSatisfy({ $0.kind == .file }) {
            return MultiPastePlan(
                payload: .files(ordered.flatMap(\.filePaths)),
                skippedImageCount: 0
            )
        }

        let images = ordered.filter { $0.kind == .image }
        let joinable = ordered.filter { $0.kind != .image }

        guard !joinable.isEmpty else {
            return MultiPastePlan(payload: .nothing, skippedImageCount: images.count)
        }

        // Plain text, even where an item carries RTF: a block assembled from several
        // sources reads as a ransom note when each part keeps its own styling.
        let text = joinable.compactMap(\.text).joined(separator: separator)
        return MultiPastePlan(payload: .text(text), skippedImageCount: images.count)
    }
}
