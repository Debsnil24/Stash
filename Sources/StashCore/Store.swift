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
}
