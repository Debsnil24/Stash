import AppKit
import Foundation
import Testing
@testable import StashCore

@MainActor
@Test func bootstrapOpensAFreshStoreCleanly() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let (store, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: Date())

    #expect(outcome == .opened)
    #expect(try store.allItems().isEmpty)
}

@MainActor
@Test func bootstrapReopensAnExistingStoreWithItsData() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    do {
        let (store, _) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
        try store.record(.text("persisted"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    }

    let (reopened, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
    #expect(outcome == .opened)
    #expect(try reopened.allItems().map(\.text) == ["persisted"])
}

@MainActor
@Test func corruptStoreIsMovedAsideAndAFreshOneStarts() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    // Write garbage where the SQLite database belongs.
    let storeURL = StashPaths.storeURL(in: dir)
    var garbage = Data("SQLite format 3\0".utf8)
    garbage.append(Data(repeating: 0, count: 4095))
    try garbage.write(to: storeURL)
    // Core Data's folder of externally stored values (large formatted copies).
    let externalData = dir.appending(path: ".Stash_SUPPORT/_EXTERNAL_DATA")
    try FileManager.default.createDirectory(at: externalData, withIntermediateDirectories: true)
    try Data("old formatting".utf8).write(to: externalData.appending(path: "blob"))

    var components = DateComponents()
    components.year = 2026
    components.month = 7
    components.day = 28
    let date = Calendar(identifier: .gregorian).date(from: components)!

    let (store, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: date)

    guard case .recovered(let movedTo) = outcome else {
        Issue.record("expected recovery, got \(outcome)")
        return
    }
    #expect(movedTo.lastPathComponent == "Stash-corrupt-2026-07-28")
    #expect(FileManager.default.fileExists(atPath: movedTo.path))
    #expect(FileManager.default.fileExists(atPath: movedTo.appending(path: ".Stash_SUPPORT/_EXTERNAL_DATA/blob").path))
    #expect(!FileManager.default.fileExists(atPath: externalData.appending(path: "blob").path))
    #expect(try store.allItems().isEmpty)

    // And the fresh store works.
    try store.record(.text("after recovery"), sourceBundleID: nil, at: date)
    #expect(try store.allItems().count == 1)
}

private func permissions(_ url: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
}

@MainActor
@Test func historyOnDiskIsOwnerOnlyAndExcludedFromBackup() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)

    let (store, _) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
    let image = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date())
    let imageFile = store.imageStore.url(forFilename: try #require(image.imageFilename))
    let settingsURL = StashPaths.settingsURL(in: dir)
    SettingsStore(url: settingsURL).settings = AppSettings()

    #expect(try permissions(dir) == 0o700)
    #expect(try permissions(StashPaths.imagesDirectory(in: dir)) == 0o700)
    #expect(try permissions(StashPaths.storeURL(in: dir)) == 0o600)
    #expect(try permissions(imageFile) == 0o600)
    #expect(try permissions(settingsURL) == 0o600)
    #expect(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}

@MainActor
@Test func deletedTextDoesNotLingerInTheWriteAheadLog() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (store, _) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
    let wal = dir.appending(path: StashPaths.storeURL(in: dir).lastPathComponent + "-wal")
    let marker = "marker-\(UUID().uuidString)"

    let item = try store.record(.text(marker), sourceBundleID: nil, at: Date())
    // Precondition: without a checkpoint the text really is in the WAL.
    #expect(try Data(contentsOf: wal).range(of: Data(marker.utf8)) != nil)

    try store.delete(item)

    let after = (try? Data(contentsOf: wal)) ?? Data()
    #expect(after.range(of: Data(marker.utf8)) == nil)
}

@MainActor
@Test func deleteAllRemovesCopiesOfACorruptStore() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    var garbage = Data("SQLite format 3\0".utf8)
    garbage.append(Data(repeating: 0, count: 4095))
    try garbage.write(to: StashPaths.storeURL(in: dir))

    let (store, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
    guard case .recovered(let movedTo) = outcome else {
        Issue.record("expected recovery, got \(outcome)")
        return
    }

    try store.deleteAll()

    #expect(!FileManager.default.fileExists(atPath: movedTo.path))
    #expect(FileManager.default.fileExists(atPath: StashPaths.storeURL(in: dir).path))
}

/// A database written by Stash 1.2.0 (text, formatted text, link, pinned image) must
/// open as-is, not be moved aside as unreadable. Guards every future schema change.
@MainActor
@Test func bootstrapOpensAStoreWrittenByVersion120() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let fixture = try #require(Bundle.module.url(forResource: "Stash-1.2.0", withExtension: "store", subdirectory: "Fixtures"))
    try FileManager.default.copyItem(at: fixture, to: StashPaths.storeURL(in: dir))

    let (store, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: Date())

    #expect(outcome == .opened)
    let items = try store.allItems()
    #expect(items.map(\.kind) == [.image, .link, .text, .text])
    #expect(items.map(\.text) == [nil, "https://example.com/1.2.0", Fixtures.sampleRTFPlainText, "plain text from 1.2.0"])
    #expect(items[0].isPinned && items[0].imageFilename != nil && items[0].imageByteCount > 0)
    let rtf = try #require(items[2].rtfData)
    #expect(NSAttributedString(rtf: rtf, documentAttributes: nil)?.string == Fixtures.sampleRTFPlainText)
    #expect(items[3].sourceBundleID == "com.apple.Notes")

    try store.record(.text("after the upgrade"), sourceBundleID: nil, at: Date())
    #expect(try store.allItems().count == 5)
}

/// Large formatting is kept in a file beside the database. It must read back intact
/// after a relaunch, and deleting the item must delete the file: deleted history
/// should not stay readable on disk.
@MainActor
@Test func largeFormattingIsStoredOutsideTheDatabaseAndDeletedWithItsItem() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    var rtf = Fixtures.sampleRTF
    rtf.append(Data(repeating: 0x20, count: 300_000))
    let externalData = dir.appending(path: ".Stash_SUPPORT/_EXTERNAL_DATA")
    let externalFiles = { (try? FileManager.default.contentsOfDirectory(atPath: externalData.path)) ?? [] }

    do {
        let (store, _) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
        try store.record(.text("big", rtf: rtf), sourceBundleID: nil, at: Date())
    }
    #expect(externalFiles().count == 1)

    let (store, _) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
    let item = try #require(try store.allItems().first)
    #expect(item.rtfData == rtf)
    try store.delete(item)
    #expect(externalFiles().isEmpty)
}
