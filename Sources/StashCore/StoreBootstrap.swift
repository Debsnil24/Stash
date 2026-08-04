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
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let imageStore = try ImageStore(directory: StashPaths.imagesDirectory(in: supportDirectory))
        let storeURL = StashPaths.storeURL(in: supportDirectory)

        do {
            let container = try Store.container(at: storeURL)
            let store = Store(container: container, imageStore: imageStore)
            // SwiftData can build a container lazily and only fail on first access, so
            // probe with a real fetch inside the `do` — otherwise a corrupt database
            // returns `.opened` here and throws somewhere the recovery path cannot see.
            _ = try store.allItems()
            return (store, .opened)
        } catch {
            log.error("Store unreadable, moving aside: \(error.localizedDescription)")
            let movedTo = try moveAside(storeURL: storeURL, in: supportDirectory, now: now)
            let container = try Store.container(at: storeURL)
            let store = Store(container: container, imageStore: imageStore)
            _ = try store.allItems()
            return (store, .recovered(movedTo: movedTo))
        }
    }

    /// Moves the database and its SQLite sidecars into `Stash-corrupt-<date>/`.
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

        let base = storeURL.lastPathComponent
        for name in [base, "\(base)-shm", "\(base)-wal"] {
            let source = supportDirectory.appending(path: name, directoryHint: .notDirectory)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try fileManager.moveItem(
                at: source,
                to: destination.appending(path: name, directoryHint: .notDirectory)
            )
        }
        return destination
    }
}
