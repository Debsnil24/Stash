import Foundation
import Testing
@testable import StashCore

/// Not the 500 default, so a test can only pass if the configured cap is the one
/// enforced — which is how the app sets it from Settings.
private let testCap = 3

@MainActor
private func makeCapStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    store.itemCap = testCap
    return (store, dir)
}

@MainActor
@Test func unpinnedItemsAreCappedAtTheConfiguredLimit() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    for index in 0..<5 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    let items = try store.allItems()
    #expect(items.count == testCap)
    #expect(items.first?.text == "item-4")
    #expect(items.last?.text == "item-2")   // the 2 oldest were evicted
}

@MainActor
@Test func pinnedItemsAreExemptFromTheItemCap() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let oldest = try store.record(.text("keep-me"), sourceBundleID: nil,
                                  at: Date(timeIntervalSince1970: 0))
    try store.setPinned(true, on: oldest)

    for index in 1..<8 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    let items = try store.allItems()
    #expect(items.count == testCap + 1)                         // cap unpinned + 1 pinned
    #expect(items.contains { $0.text == "keep-me" })
}

@MainActor
@Test func evictingAnImageRowDeletesItsBackingFile() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let image = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil,
                                 at: Date(timeIntervalSince1970: 0))
    let filename = try #require(image.imageFilename)

    for index in 1...testCap {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    #expect(try store.imageStore.existingFilenames().contains(filename) == false)
}
