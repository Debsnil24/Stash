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
    public var rtfData: Data?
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

    /// Human-readable app name from the bundle identifier, or nil if not found.
    public var appName: String? {
        guard let bundleID = sourceBundleID else { return nil }
        return NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier == bundleID }?
            .localizedName
            ?? bundleID
    }
}
