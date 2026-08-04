import Foundation
import SwiftData

/// Persistence, ordering, dedupe. Everything here runs on the main actor because
/// `ModelContext` and `ClipboardItem` are not Sendable.
@MainActor
public final class Store {
    public static let itemCap = 500
    public static let imageBudgetBytes = 500 * 1024 * 1024

    public let imageStore: ImageStore
    private let container: ModelContainer
    private let context: ModelContext

    public init(container: ModelContainer, imageStore: ImageStore) {
        self.container = container
        self.imageStore = imageStore
        self.context = ModelContext(container)
    }

    public static func container(at storeURL: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration(url: storeURL)
        return try ModelContainer(
            for: ClipboardItem.self,
            migrationPlan: StashMigrationPlan.self,
            configurations: configuration
        )
    }

    public static func inMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: ClipboardItem.self,
            migrationPlan: StashMigrationPlan.self,
            configurations: configuration
        )
    }

    /// Newest-copied first.
    public func allItems() throws -> [ClipboardItem] {
        let descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)]
        )
        return try context.fetch(descriptor)
    }

    /// Insert, or promote an existing row with the same content hash to the top.
    /// Promotion preserves `createdAt` and `isPinned`, and never writes a second image file.
    @discardableResult
    public func record(
        _ content: CapturedContent,
        sourceBundleID: String?,
        at date: Date
    ) throws -> ClipboardItem {
        if let existing = try item(withHash: content.contentHash) {
            existing.lastCopiedAt = date
            if let sourceBundleID { existing.sourceBundleID = sourceBundleID }
            try context.save()
            return existing
        }

        var imageFilename: String?
        var imageByteCount = 0
        if case .image(let png) = content.payload {
            imageFilename = try imageStore.write(png: png)
            imageByteCount = png.count
        }

        var rtfData: Data?
        if case .richText(let rtf, _) = content.payload {
            rtfData = rtf
        }

        let item = ClipboardItem(
            contentHash: content.contentHash,
            kind: content.kind,
            text: content.previewText,
            rtfData: rtfData,
            imageFilename: imageFilename,
            imageByteCount: imageByteCount,
            sourceBundleID: sourceBundleID,
            createdAt: date,
            lastCopiedAt: date
        )
        context.insert(item)
        try context.save()
        try enforceItemCap()
        try enforceImageBudget()
        return item
    }

    private func item(withHash hash: String) throws -> ClipboardItem? {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.contentHash == hash }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Persist pending changes made directly on a fetched item (e.g. `isPinned`).
    public func save() throws {
        try context.save()
    }

    /// Filtering happens in memory. At a 500-item cap this is instantaneous and
    /// keeps the search semantics (case/diacritic-insensitive substring) out of the
    /// predicate language.
    public func items(matching query: String, kind: ItemKind?) throws -> [ClipboardItem] {
        var items = try allItems()
        if let kind {
            items = items.filter { $0.kind == kind }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            guard let text = $0.text else { return false }
            return text.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    public func setPinned(_ pinned: Bool, on item: ClipboardItem) throws {
        item.isPinned = pinned
        try context.save()
    }

    public func delete(_ item: ClipboardItem) throws {
        if let filename = item.imageFilename {
            _ = try? imageStore.delete(filename: filename)
        }
        context.delete(item)
        try context.save()
    }

    public func deleteAll() throws {
        let items = try allItems()
        for item in items {
            if let filename = item.imageFilename {
                _ = try? imageStore.delete(filename: filename)
            }
            context.delete(item)
        }
        try context.save()
    }

    /// Tests set a small budget so they do not have to write 500 MB of PNGs.
    public var imageBudgetBytesOverride: Int?

    public var effectiveImageBudget: Int {
        imageBudgetBytesOverride ?? Self.imageBudgetBytes
    }

    public func totalImageBytes() throws -> Int {
        try allItems().reduce(0) { $0 + ($1.imageFilename == nil ? 0 : $1.imageByteCount) }
    }

    /// A second, independent budget. Evicts oldest image rows (and their files) until
    /// unpinned image bytes fit. Pinned images never count and are never evicted.
    public func enforceImageBudget() throws {
        let images = try allItems().filter { $0.imageFilename != nil }
        var unpinnedBytes = images.filter { !$0.isPinned }.reduce(0) { $0 + $1.imageByteCount }
        guard unpinnedBytes > effectiveImageBudget else { return }

        for item in images.reversed() where !item.isPinned {   // oldest first
            guard unpinnedBytes > effectiveImageBudget else { break }
            unpinnedBytes -= item.imageByteCount
            if let filename = item.imageFilename {
                _ = try? imageStore.delete(filename: filename)
            }
            context.delete(item)
        }
        try context.save()
    }

    /// Keep at most `itemCap` unpinned items, oldest by last-copied evicted first.
    /// Pinned items do not count toward the cap and are never evicted.
    public func enforceItemCap() throws {
        let unpinned = try allItems().filter { !$0.isPinned }
        guard unpinned.count > Self.itemCap else { return }
        for item in unpinned.dropFirst(Self.itemCap) {
            if let filename = item.imageFilename {
                _ = try? imageStore.delete(filename: filename)
            }
            context.delete(item)
        }
        try context.save()
    }
}
