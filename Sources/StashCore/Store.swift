import Foundation
import os
import SQLite3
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
    private let log = Logger(subsystem: "com.debsnil.stash", category: "store")

    /// History in display order, fetched once and then kept in step by every write
    /// below, so the panel can reopen and search without going back to SQLite. `nil`
    /// until first read, and again after `save()`, which cannot tell what changed.
    /// Assumes this `Store` is the only writer while the app runs: a second context
    /// (the seeding tool, a test's bulk insert) must finish before the first read.
    private var displayed: [ClipboardItem]? {
        didSet { revision &+= 1 }
    }
    /// Bumped whenever `allItems()` may return something different, so callers can
    /// skip recomputing what they derive from it.
    public private(set) var revision = 0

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
    /// `Bool` key path, and the stable partition runs once per fetch, not per call.
    public func allItems() throws -> [ClipboardItem] {
        if let displayed { return displayed }
        let byRecency = try context.fetch(byRecency())
        let ordered = byRecency.filter(\.isPinned) + byRecency.filter { !$0.isPinned }
        displayed = ordered
        return ordered
    }

    /// Eviction order, independent of display order: newest-copied first, pins ignored.
    /// `allItems()` sorts pins to the front, which would otherwise make the cap and the
    /// image budget evict the *newest* unpinned rows.
    private func byRecency(_ predicate: Predicate<ClipboardItem>? = nil) -> FetchDescriptor<ClipboardItem> {
        FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)])
    }

    /// Display order: pinned before unpinned, then newest-copied first.
    private static func precedes(_ lhs: ClipboardItem, _ rhs: ClipboardItem) -> Bool {
        lhs.isPinned != rhs.isPinned ? lhs.isPinned : lhs.lastCopiedAt > rhs.lastCopiedAt
    }

    /// Moves `item` (or inserts a new one) to where display order puts it. Binary
    /// search: a linear scan reads model properties row by row, about 15 ms past
    /// 20,000 pinned rows to place a new unpinned one.
    private func reposition(_ item: ClipboardItem) {
        guard var list = displayed else { return }
        displayed = nil   // release the stored copy so the edits below happen in place
        list.removeAll { $0 === item }
        var low = list.startIndex, high = list.endIndex
        while low < high {
            let mid = (low + high) / 2
            if Self.precedes(item, list[mid]) { high = mid } else { low = mid + 1 }
        }
        list.insert(item, at: low)
        displayed = list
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
            reposition(existing)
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
        reposition(item)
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
    /// The display order may have changed in ways the store cannot see, so the next
    /// `allItems()` refetches.
    public func save() throws {
        try context.save()
        displayed = nil
    }

    /// Filtering happens in memory, over the list the caller already holds, so
    /// per-category counts and the filtered list come from one read and a keystroke
    /// never touches SQLite. `localizedStandardContains` is the case- and
    /// diacritic-insensitive substring match Finder uses; it is about four times faster
    /// than `range(of:options:)` with the same flags, which matters at 20,000 rows.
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
            $0.text?.localizedStandardContains(trimmed) ?? false
        }
    }

    public func setPinned(_ pinned: Bool, on item: ClipboardItem) throws {
        item.isPinned = pinned
        try context.save()
        reposition(item)
    }

    public func delete(_ item: ClipboardItem) throws {
        remove([item])
        try context.save()
        checkpointWAL()
    }

    /// Everything, including copies of an unreadable database that `StoreBootstrap`
    /// moved aside: "clear history" should leave no history behind.
    public func deleteAll() throws {
        remove(try allItems())
        try context.save()
        checkpointWAL()

        guard let support = storeURL?.deletingLastPathComponent() else { return }
        let fileManager = FileManager.default
        for url in try fileManager.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)
        where url.lastPathComponent.hasPrefix(StashPaths.corruptStorePrefix) {
            try fileManager.removeItem(at: url)
        }
    }

    /// The database file, or nil for an in-memory store.
    private var storeURL: URL? {
        guard let configuration = container.configurations.first,
              !configuration.isStoredInMemoryOnly
        else { return nil }
        return configuration.url
    }

    /// SQLite keeps recently written pages in `Stash.store-wal` until a checkpoint,
    /// so text the user just deleted would otherwise stay readable there. SwiftData
    /// offers no checkpoint hook, so a second connection runs the pragma directly.
    /// Best-effort: a failure is logged, never thrown — the delete itself succeeded.
    private func checkpointWAL() {
        guard let storeURL else { return }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            log.error("Could not open the store to checkpoint it")
            return
        }
        sqlite3_busy_timeout(db, 200)

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        // The pragma's first column is 1 when a reader blocked the checkpoint.
        guard sqlite3_prepare_v2(db, "PRAGMA wal_checkpoint(TRUNCATE)", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW,
              sqlite3_column_int(statement, 0) == 0
        else {
            log.error("WAL checkpoint did not complete: \(String(cString: sqlite3_errmsg(db)))")
            return
        }
    }

    /// The image file goes with its row, so neither outlives the other. Takes a batch
    /// so the display list is filtered once, not once per evicted row.
    private func remove(_ items: [ClipboardItem]) {
        guard !items.isEmpty else { return }
        for item in items {
            if let filename = item.imageFilename {
                _ = try? imageStore.delete(filename: filename)
            }
            context.delete(item)
        }
        guard var list = displayed else { return }
        displayed = nil
        let gone = Set(items.map(ObjectIdentifier.init))
        list.removeAll { gone.contains(ObjectIdentifier($0)) }
        displayed = list
    }

    /// A second, independent budget. Evicts oldest image rows (and their files) until
    /// unpinned image bytes fit. Pinned images never count and are never evicted.
    /// Reads only unpinned image rows, which the item cap already bounds.
    public func enforceImageBudget() throws {
        let images = try context.fetch(byRecency(#Predicate { $0.imageFilename != nil && !$0.isPinned }))
        var unpinnedBytes = images.reduce(0) { $0 + $1.imageByteCount }
        guard unpinnedBytes > imageBudgetBytes else { return }

        var doomed: [ClipboardItem] = []
        for item in images.reversed() {   // oldest first
            guard unpinnedBytes > imageBudgetBytes else { break }
            unpinnedBytes -= item.imageByteCount
            doomed.append(item)
        }
        remove(doomed)
        try context.save()
    }

    /// Keep at most `itemCap` unpinned items, oldest by last-copied evicted first.
    /// Pinned items do not count toward the cap and are never evicted.
    /// Counts first, so the common case (under the cap) never loads a row.
    public func enforceItemCap() throws {
        let unpinned = #Predicate<ClipboardItem> { !$0.isPinned }
        guard try context.fetchCount(FetchDescriptor(predicate: unpinned)) > itemCap else { return }
        var overflow = byRecency(unpinned)
        overflow.fetchOffset = itemCap
        remove(try context.fetch(overflow))
        try context.save()
    }

    /// Deletes every unpinned item whose `lastCopiedAt` is older than `now` minus
    /// `expiryInterval`. Pinned items are exempt, same as the item cap and the image
    /// budget. A no-op when expiry is off.
    public func enforceExpiry(now: Date) throws {
        guard let expiryInterval else { return }
        let cutoff = now.addingTimeInterval(-expiryInterval)
        let stale = try context.fetch(FetchDescriptor(predicate: expirable(before: cutoff)))
        guard !stale.isEmpty else { return }
        remove(stale)
        try context.save()
    }

    /// Counts unpinned items that `enforceExpiry` would delete for a given threshold,
    /// without actually deleting them. Used by the pre-change warning dialog so the
    /// user sees an accurate number before committing a shorter expiry duration.
    public func countExpirable(threshold: TimeInterval, now: Date) throws -> Int {
        try context.fetchCount(FetchDescriptor(predicate: expirable(before: now.addingTimeInterval(-threshold))))
    }

    private func expirable(before cutoff: Date) -> Predicate<ClipboardItem> {
        #Predicate { !$0.isPinned && $0.lastCopiedAt < cutoff }
    }
}
