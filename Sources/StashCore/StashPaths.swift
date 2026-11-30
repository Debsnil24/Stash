import Foundation

/// Every on-disk location Stash uses. `base` is injectable so tests never touch
/// the real `~/Library/Application Support`.
public enum StashPaths {
    public static func defaultBaseDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    public static func supportDirectory(base: URL) -> URL {
        base.appending(path: "Stash", directoryHint: .isDirectory)
    }

    public static func storeURL(in support: URL) -> URL {
        support.appending(path: "Stash.store", directoryHint: .notDirectory)
    }

    public static func imagesDirectory(in support: URL) -> URL {
        support.appending(path: "images", directoryHint: .isDirectory)
    }

    public static func settingsURL(in support: URL) -> URL {
        support.appending(path: "settings.json", directoryHint: .notDirectory)
    }

    /// Destination name for a database that could not be read. Date only — a second
    /// corruption on the same day gets a numeric suffix from `StoreBootstrap` (Task 14).
    public static func corruptStoreName(for date: Date) -> String {
        let stamp = date.formatted(
            .verbatim(
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)",
                timeZone: .current,
                calendar: Calendar(identifier: .gregorian)
            )
        )
        return corruptStorePrefix + stamp
    }

    static let corruptStorePrefix = "Stash-corrupt-"
}

extension FileManager {
    /// 0700 for folders, 0600 for files. Clipboard history is as private as the
    /// clipboard it came from, so nothing here is readable by other local users.
    func restrictToOwner(_ url: URL, isDirectory: Bool) throws {
        try setAttributes([.posixPermissions: isDirectory ? 0o700 : 0o600], ofItemAtPath: url.path)
    }
}
