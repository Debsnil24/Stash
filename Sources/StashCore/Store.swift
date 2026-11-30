import Foundation
import SwiftData

/// Persistence, ordering, dedupe. Everything here runs on the main actor because
/// `ModelContext` and `ClipboardItem` are not Sendable.
@MainActor
public final class Store {
    /// How many unpinned items to keep. The app sets this from Settings.
    public var itemCap = 500
    /// Unpinned image bytes to keep. Tests lower it so they need not write 500 MB.
    public var imageBudgetBytes = 500 * 1024 * 1024
    /// Age-based eviction. `nil` (the default) means off, so no existing user's
    /// history is touched unless they opt in from Settings.
    public var expiryInterval: TimeInterval?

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

    /// Pinned items first, then newest-copied first within each group. Pinning that
    /// did not move the row to the top made the pin look broken — it only exempted
    /// the item from the cap.
    /// The pinned/unpinned split is done in memory: `SortDescriptor` cannot sort on a
    /// `Bool` key path, and a stable partition of at most 500 rows costs nothing.
    public func allItems() throws -> [ClipboardItem] {
        let byRecency = try itemsByRecency()
        return byRecency.filter(\.isPinned) + byRecency.filter { !$0.isPinned }
    }

    /// Eviction order, independent of display order: oldest-copied last, pins ignored.
    /// `allItems()` sorts pins to the front, which would otherwise make the cap and the
    /// image budget evict the *newest* unpinned rows.
    private func itemsByRecency() throws -> [ClipboardItem] {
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

        let item = ClipboardItem(
            contentHash: content.contentHash,
            kind: content.kind,
            text: content.previewText,
            rtfData: content.rtfData,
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
        try enforceExpiry(now: date)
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
    /// predicate language. Takes the list the caller already holds, so per-category
    /// counts and the filtered list come from one fetch.
    public static func filter(
        _ items: [ClipboardItem],
        matching query: String,
        kind: ItemKind?
    ) -> [ClipboardItem] {
        var items = items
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
        remove(item)
        try context.save()
    }

    public func deleteAll() throws {
        try allItems().forEach(remove)
        try context.save()
    }

    /// The image file goes with its row, so neither outlives the other.
    private func remove(_ item: ClipboardItem) {
        if let filename = item.imageFilename {
            _ = try? imageStore.delete(filename: filename)
        }
        context.delete(item)
    }

    /// A second, independent budget. Evicts oldest image rows (and their files) until
    /// unpinned image bytes fit. Pinned images never count and are never evicted.
    public func enforceImageBudget() throws {
        let images = try itemsByRecency().filter { $0.imageFilename != nil }
        var unpinnedBytes = images.filter { !$0.isPinned }.reduce(0) { $0 + $1.imageByteCount }
        guard unpinnedBytes > imageBudgetBytes else { return }

        for item in images.reversed() where !item.isPinned {   // oldest first
            guard unpinnedBytes > imageBudgetBytes else { break }
            unpinnedBytes -= item.imageByteCount
            remove(item)
        }
        try context.save()
    }

    /// Keep at most `itemCap` unpinned items, oldest by last-copied evicted first.
    /// Pinned items do not count toward the cap and are never evicted.
    public func enforceItemCap() throws {
        let unpinned = try itemsByRecency().filter { !$0.isPinned }
        guard unpinned.count > itemCap else { return }
        unpinned.dropFirst(itemCap).forEach(remove)
        try context.save()
    }

    /// Deletes every unpinned item whose `lastCopiedAt` is older than `now` minus
    /// `expiryInterval`. Pinned items are exempt, same as the item cap and the image
    /// budget. A no-op when expiry is off.
    public func enforceExpiry(now: Date) throws {
        guard let expiryInterval else { return }
        let stale = try expirable(before: now.addingTimeInterval(-expiryInterval))
        guard !stale.isEmpty else { return }
        stale.forEach(remove)
        try context.save()
    }

    /// Counts unpinned items that `enforceExpiry` would delete for a given threshold,
    /// without actually deleting them. Used by the pre-change warning dialog so the
    /// user sees an accurate number before committing a shorter expiry duration.
    public func countExpirable(threshold: TimeInterval, now: Date) throws -> Int {
        try expirable(before: now.addingTimeInterval(-threshold)).count
    }

    private func expirable(before cutoff: Date) throws -> [ClipboardItem] {
        try itemsByRecency().filter { !$0.isPinned && $0.lastCopiedAt < cutoff }
    }
}
