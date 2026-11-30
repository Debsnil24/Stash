import Foundation
import os
import SwiftData

/// Opens the store, or recovers from an unreadable one by moving it aside.
/// Never crash-loops: a corrupt database costs history, not the app.
public enum StoreBootstrap {
    public enum Outcome: Equatable, Sendable {
        case opened
        case recovered(movedTo: URL)
    }

    private static let log = Logger(subsystem: "com.debsnil.stash", category: "bootstrap")

    @MainActor
    public static func open(supportDirectory: URL, now: Date) throws -> (store: Store, outcome: Outcome) {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        // Every launch, so a folder created by an older build is tightened too.
        try fileManager.restrictToOwner(supportDirectory, isDirectory: true)
        // Clipboard history has no business in a Time Machine or iCloud backup.
        // Best-effort: failing to set the flag is no reason to refuse to start.
        var support = supportDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try support.setResourceValues(values)
        } catch {
            log.error("Could not exclude history from backups: \(error.localizedDescription)")
        }

        let imageStore = try ImageStore(directory: StashPaths.imagesDirectory(in: supportDirectory))
        let storeURL = StashPaths.storeURL(in: supportDirectory)

        let opened: (store: Store, outcome: Outcome)
        do {
            let container = try Store.container(at: storeURL)
            let store = Store(container: container, imageStore: imageStore)
            // SwiftData can build a container lazily and only fail on first access, so
            // probe with a real fetch inside the `do` — otherwise a corrupt database
            // returns `.opened` here and throws somewhere the recovery path cannot see.
            _ = try store.allItems()
            opened = (store, .opened)
        } catch {
            log.error("Store unreadable, moving aside: \(error.localizedDescription)")
            let movedTo = try moveAside(storeURL: storeURL, in: supportDirectory, now: now)
            let container = try Store.container(at: storeURL)
            let store = Store(container: container, imageStore: imageStore)
            _ = try store.allItems()
            opened = (store, .recovered(movedTo: movedTo))
        }

        for url in databaseFiles(storeURL) where fileManager.fileExists(atPath: url.path) {
            try fileManager.restrictToOwner(url, isDirectory: false)
        }
        return opened
    }

    /// The database and its SQLite sidecars.
    private static func databaseFiles(_ storeURL: URL) -> [URL] {
        let base = storeURL.lastPathComponent
        return [base, "\(base)-shm", "\(base)-wal"].map {
            storeURL.deletingLastPathComponent().appending(path: $0, directoryHint: .notDirectory)
        }
    }

    /// Moves the database, its SQLite sidecars and Core Data's folder of externally
    /// stored values into `Stash-corrupt-<date>/`. The folder goes too, so "clear
    /// history" (which deletes these copies) leaves none of it behind.
    private static func moveAside(storeURL: URL, in supportDirectory: URL, now: Date) throws -> URL {
        let fileManager = FileManager.default
        var destination = supportDirectory.appending(
            path: StashPaths.corruptStoreName(for: now),
            directoryHint: .isDirectory
        )
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = supportDirectory.appending(
                path: "\(StashPaths.corruptStoreName(for: now))-\(suffix)",
                directoryHint: .isDirectory
            )
            suffix += 1
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        let externalData = storeURL.deletingLastPathComponent().appending(
            path: ".\(storeURL.deletingPathExtension().lastPathComponent)_SUPPORT",
            directoryHint: .isDirectory
        )
        for source in databaseFiles(storeURL) + [externalData] where fileManager.fileExists(atPath: source.path) {
            try fileManager.moveItem(
                at: source,
                to: destination.appending(path: source.lastPathComponent)
            )
        }
        return destination
    }
}
