import AppKit
import Foundation
import SwiftData

@Model
public final class ClipboardItem {
    /// SHA-256 of the content. The dedupe key. Not marked `.unique` — promotion
    /// semantics (preserve `createdAt` and `isPinned`) are handled explicitly in `Store`.
    public var contentHash: String = ""
    /// Raw value of `ItemKind`. Stored as a String so fetches and filters stay simple.
    public var kindRaw: String = ItemKind.text.rawValue
    /// Plain text for `.text`, the plain rendering for `.richText`, `nil` for `.image`.
    public var text: String?
    /// Up to 2 MB per item. External storage lets SQLite keep large values in files
    /// beside the database (`.Stash_SUPPORT`), loaded only when read, so fetching the
    /// list does not pull every formatted copy into memory. Rows written before 1.2.1
    /// keep their inline value and read back unchanged.
    @Attribute(.externalStorage) public var rtfData: Data?
    /// `<uuid>.png` relative to the images directory. Bytes live in `ImageStore`.
    public var imageFilename: String?
    public var imageByteCount: Int = 0
    /// Best-effort: inferred from the frontmost app, not reported by NSPasteboard.
    public var sourceBundleID: String?
    /// First time this content was ever seen. Survives promotion.
    public var createdAt: Date = Date.distantPast
    /// Most recent time this content was copied. Drives ordering and eviction.
    public var lastCopiedAt: Date = Date.distantPast
    public var isPinned: Bool = false

    public init(
        contentHash: String,
        kind: ItemKind,
        text: String?,
        rtfData: Data?,
        imageFilename: String?,
        imageByteCount: Int,
        sourceBundleID: String?,
        createdAt: Date,
        lastCopiedAt: Date,
        isPinned: Bool = false
    ) {
        self.contentHash = contentHash
        self.kindRaw = kind.rawValue
        self.text = text
        self.rtfData = rtfData
        self.imageFilename = imageFilename
        self.imageByteCount = imageByteCount
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
        self.lastCopiedAt = lastCopiedAt
        self.isPinned = isPinned
    }

    public var kind: ItemKind {
        get { ItemKind(rawValue: kindRaw) ?? .text }
        set { kindRaw = newValue.rawValue }
    }

    /// Human-readable app name from the bundle identifier, or nil if unattributed.
    /// Resolution is memoised in `AppInfoCache` — this is read from SwiftUI `body`.
    @MainActor
    public var appName: String? {
        sourceBundleID.map(AppInfoCache.displayName(for:))
    }

    @MainActor
    public var appIcon: NSImage? {
        sourceBundleID.flatMap(AppInfoCache.icon(for:))
    }

    /// True when the source offered formatting alongside the text. Not a category —
    /// a bolded sentence is still `.text` (see `ItemKind`).
    public var hasFormatting: Bool { rtfData != nil }

    /// Non-empty only for `.file` items. One absolute path per line in `text`.
    public var filePaths: [String] {
        guard kind == .file, let text else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    /// The stored `#RRGGBB`/`#RRGGBBAA` string, for `.color` items only.
    public var colorHex: String? {
        kind == .color ? text : nil
    }
}
