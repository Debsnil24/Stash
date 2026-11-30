import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    return (store, dir)
}

@MainActor
@Test func recordingTextStoresOneRow() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("hello"), sourceBundleID: "com.apple.Safari", at: Date(timeIntervalSince1970: 100))

    let items = try store.allItems()
    #expect(items.count == 1)
    #expect(items[0].kind == .text)
    #expect(items[0].text == "hello")
    #expect(items[0].sourceBundleID == "com.apple.Safari")
    #expect(items[0].createdAt == Date(timeIntervalSince1970: 100))
    #expect(items[0].lastCopiedAt == Date(timeIntervalSince1970: 100))
}

@MainActor
@Test func recordingFormattedTextKeepsBothRTFAndPlainText() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(
        .text(Fixtures.sampleRTFPlainText, rtf: Fixtures.sampleRTF),
        sourceBundleID: nil,
        at: Date(timeIntervalSince1970: 100)
    )

    let item = try store.allItems()[0]
    // Formatting is an attribute, not a category: this is still a Text item.
    #expect(item.kind == .text)
    #expect(item.hasFormatting)
    #expect(item.rtfData == Fixtures.sampleRTF)
    #expect(item.text == Fixtures.sampleRTFPlainText)
}

@MainActor
@Test func recordingAFileStoresItsPaths() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.file(paths: ["/tmp/a.txt", "/tmp/b.txt"]), sourceBundleID: nil, at: Date())

    let item = try store.allItems()[0]
    #expect(item.kind == .file)
    #expect(item.filePaths == ["/tmp/a.txt", "/tmp/b.txt"])
}

@MainActor
@Test func recordingAColorStoresItsHex() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.color(hex: "#ff00aa"), sourceBundleID: nil, at: Date())

    let item = try store.allItems()[0]
    #expect(item.kind == .color)
    #expect(item.colorHex == "#FF00AA")
}

@MainActor
@Test func pinnedItemsSortAboveNewerUnpinnedOnes() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let old = try store.record(.text("old"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.text("new"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))
    try store.setPinned(true, on: old)

    #expect(try store.allItems().map(\.text) == ["old", "new"])
}

@MainActor
@Test func recordingImageWritesAFileAndStoresItsName() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let item = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date())

    #expect(item.kind == .image)
    let filename = try #require(item.imageFilename)
    #expect(item.imageByteCount == Fixtures.onePixelPNG.count)
    #expect(store.imageStore.data(forFilename: filename) == Fixtures.onePixelPNG)
}

@MainActor
@Test func recopyingPromotesTheExistingRowInsteadOfDuplicating() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 100))
    try store.record(.text("world"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 200))
    try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 300))

    let items = try store.allItems()
    #expect(items.count == 2)
    #expect(items[0].text == "hello")            // newest first
    #expect(items[0].lastCopiedAt == Date(timeIntervalSince1970: 300))
    #expect(items[0].createdAt == Date(timeIntervalSince1970: 100))  // original creation preserved
}

@MainActor
@Test func promotionPreservesThePinnedFlag() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let item = try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 100))
    item.isPinned = true
    try store.save()

    try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 300))

    let items = try store.allItems()
    #expect(items.count == 1)
    #expect(items[0].isPinned)
}

@MainActor
@Test func promotingAnImageDoesNotWriteASecondFile() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 100))
    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 200))

    #expect(try store.allItems().count == 1)
    #expect(try store.imageStore.existingFilenames().count == 1)
}

/// `allItems()` is served from a list the store keeps in step with its own writes.
/// After every kind of write, it must match what a fresh fetch returns.
@MainActor
@Test func cachedOrderMatchesAFreshFetchAfterEveryWrite() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let container = try Store.inMemoryContainer()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: container, imageStore: images)
    store.itemCap = 4
    store.expiryInterval = 1_000
    _ = try store.allItems()   // start the cache before the first write

    func expectFresh(_ step: Comment) throws {
        let fresh = try Store(container: container, imageStore: images).allItems()
        #expect(try store.allItems().map(\.contentHash) == fresh.map(\.contentHash), step)
    }

    let base = Date(timeIntervalSince1970: 10_000)
    for index in 0..<4 {
        try store.record(.text("item \(index)"), sourceBundleID: nil, at: base + Double(index))
    }
    try expectFresh("insert")
    try store.record(.text("item 0"), sourceBundleID: nil, at: base + 10)
    try expectFresh("promote")
    let pinned = try store.allItems()[2]
    try store.setPinned(true, on: pinned)
    try expectFresh("pin")
    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: base + 11)
    try store.record(.text("item 5"), sourceBundleID: nil, at: base + 12)
    try expectFresh("cap eviction")
    try store.setPinned(false, on: pinned)
    try expectFresh("unpin")
    try store.delete(try store.allItems()[1])
    try expectFresh("delete")
    // Past the cap again, and everything but the new row is past the expiry age.
    try store.record(.text("late"), sourceBundleID: nil, at: base + 1_200)
    try expectFresh("cap and expiry")
    #expect(try store.allItems().map(\.text) == ["late"])
}
