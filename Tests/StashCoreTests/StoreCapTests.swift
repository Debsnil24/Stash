import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeCapStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    // Set the way the app sets it from Settings, so the tests exercise that path
    // rather than a default nobody configures.
    store.itemCap = 500
    return (store, dir)
}

@MainActor
@Test func unpinnedItemsAreCappedAtFiveHundred() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    for index in 0..<510 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    let items = try store.allItems()
    #expect(items.count == 500)
    #expect(items.first?.text == "item-509")
    #expect(items.last?.text == "item-10")   // the 10 oldest were evicted
}

@MainActor
@Test func pinnedItemsAreExemptFromTheItemCap() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let oldest = try store.record(.text("keep-me"), sourceBundleID: nil,
                                  at: Date(timeIntervalSince1970: 0))
    try store.setPinned(true, on: oldest)

    for index in 1..<520 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    let items = try store.allItems()
    #expect(items.count == 501)                                  // 500 unpinned + 1 pinned
    #expect(items.contains { $0.text == "keep-me" })
}

@MainActor
@Test func evictingAnImageRowDeletesItsBackingFile() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let image = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil,
                                 at: Date(timeIntervalSince1970: 0))
    let filename = try #require(image.imageFilename)

    for index in 1...500 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    #expect(try store.imageStore.existingFilenames().contains(filename) == false)
}
