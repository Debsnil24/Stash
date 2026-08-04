import Foundation
import os

public struct ReconciliationReport: Equatable, Sendable {
    public let removedRows: Int
    public let deletedFiles: Int

    public init(removedRows: Int, deletedFiles: Int) {
        self.removedRows = removedRows
        self.deletedFiles = deletedFiles
    }

    public var isClean: Bool { removedRows == 0 && deletedFiles == 0 }
}

/// Run once at launch. Rows and files can drift apart if the app is killed between the
/// two writes, or if a file is removed outside the app.
@MainActor
public enum Reconciler {
    private static let log = Logger(subsystem: "com.debsnil.stash", category: "reconcile")

    public static func reconcile(store: Store) throws -> ReconciliationReport {
        let items = try store.allItems()
        let onDisk = try store.imageStore.existingFilenames()

        var referenced = Set<String>()
        var removedRows = 0

        for item in items {
            guard let filename = item.imageFilename else { continue }
            // Pinned items are never removed or evicted during reconciliation —
            // their files are preserved even if the row becomes inconsistent.
            // The user can unpin and remove them manually.
            if onDisk.contains(filename) {
                referenced.insert(filename)
            } else if !item.isPinned {
                log.notice("Removing unpinned row whose image file is missing: \(filename)")
                try store.delete(item)
                removedRows += 1
            }
            // Pinned items with missing files are left alone.
        }

        var deletedFiles = 0
        for filename in onDisk.subtracting(referenced) {
            log.notice("Deleting orphaned image file: \(filename)")
            try store.imageStore.delete(filename: filename)
            deletedFiles += 1
        }

        return ReconciliationReport(removedRows: removedRows, deletedFiles: deletedFiles)
    }
}
