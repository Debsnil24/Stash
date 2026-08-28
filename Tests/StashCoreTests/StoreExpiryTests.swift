import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeExpiryStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    return (Store(container: try Store.inMemoryContainer(), imageStore: images), dir)
}

@MainActor
@Test func enforceExpiryIsANoOpWhenTheOverrideIsNil() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_000_000)
    try store.record(.text("ancient"), sourceBundleID: nil, at: now.addingTimeInterval(-1_000_000))

    #expect(store.expiryOverride == nil)
    try store.enforceExpiry(now: now)

    #expect(try store.allItems().count == 1)
}

@MainActor
@Test func enforceExpiryDeletesOnlyItemsOlderThanTheThreshold() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_000_000)
    let oneWeek: TimeInterval = 7 * 24 * 60 * 60
    store.expiryOverride = oneWeek

    // Older than the threshold: should be evicted.
    try store.record(.text("stale"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek - 10))
    // Within the threshold: should survive.
    try store.record(.text("fresh"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek + 10))

    try store.enforceExpiry(now: now)

    let items = try store.allItems()
    #expect(items.count == 1)
    #expect(items.first?.text == "fresh")
}

@MainActor
@Test func enforceExpiryExemptsPinnedItems() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_000_000)
    let oneWeek: TimeInterval = 7 * 24 * 60 * 60
    store.expiryOverride = oneWeek

    let stale = try store.record(.text("pinned-but-stale"), sourceBundleID: nil,
                                  at: now.addingTimeInterval(-oneWeek * 10))
    try store.setPinned(true, on: stale)

    try store.enforceExpiry(now: now)

    let items = try store.allItems()
    #expect(items.count == 1)
    #expect(items.first?.text == "pinned-but-stale")
}

@MainActor
@Test func enforceExpiryDeletesAnEvictedImageRowsBackingFile() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_000_000)
    let oneWeek: TimeInterval = 7 * 24 * 60 * 60
    store.expiryOverride = oneWeek

    let image = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil,
                                 at: now.addingTimeInterval(-oneWeek - 10))
    let filename = try #require(image.imageFilename)

    try store.enforceExpiry(now: now)

    #expect(try store.allItems().isEmpty)
    #expect(try store.imageStore.existingFilenames().contains(filename) == false)
}

@MainActor
@Test func recordingANewItemEnforcesExpiryOnExistingStaleItems() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let start = Date(timeIntervalSince1970: 1_000_000)
    let oneWeek: TimeInterval = 7 * 24 * 60 * 60
    store.expiryOverride = oneWeek

    try store.record(.text("stale"), sourceBundleID: nil, at: start)
    // A later copy, past the threshold relative to the first item, triggers the
    // sweep inside `record(_:sourceBundleID:at:)` itself.
    try store.record(.text("new"), sourceBundleID: nil, at: start.addingTimeInterval(oneWeek + 10))

    let items = try store.allItems()
    #expect(items.count == 1)
    #expect(items.first?.text == "new")
}

@MainActor
@Test func countExpirableReturnsZeroWhenNoItemsAreOldEnough() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_000_000)
    let oneWeek: TimeInterval = 7 * 24 * 60 * 60

    try store.record(.text("fresh"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek + 10))

    let count = try store.countExpirable(threshold: oneWeek, now: now)
    #expect(count == 0)
}

@MainActor
@Test func countExpirableCountsOnlyUnpinnedItemsOlderThanTheThreshold() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_000_000)
    let oneWeek: TimeInterval = 7 * 24 * 60 * 60

    // Two stale unpinned items.
    try store.record(.text("stale-1"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek - 10))
    try store.record(.text("stale-2"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek - 20))
    // One fresh unpinned item.
    try store.record(.text("fresh"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek + 10))
    // One stale but pinned item — should be exempt.
    let pinned = try store.record(.text("pinned-stale"), sourceBundleID: nil,
                                   at: now.addingTimeInterval(-oneWeek - 30))
    try store.setPinned(true, on: pinned)

    let count = try store.countExpirable(threshold: oneWeek, now: now)
    #expect(count == 2)
}

@MainActor
@Test func countExpirableDoesNotDeleteAnything() throws {
    let (store, dir) = try makeExpiryStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let now = Date(timeIntervalSince1970: 1_000_000)
    let oneWeek: TimeInterval = 7 * 24 * 60 * 60

    try store.record(.text("stale"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek - 10))
    try store.record(.text("fresh"), sourceBundleID: nil, at: now.addingTimeInterval(-oneWeek + 10))

    _ = try store.countExpirable(threshold: oneWeek, now: now)

    // Nothing was actually deleted — countExpirable is read-only.
    #expect(try store.allItems().count == 2)
}
