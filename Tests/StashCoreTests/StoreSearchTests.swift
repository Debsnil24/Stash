import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeSearchStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    try store.record(.text("Hello World"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.text("Hello rich world", rtf: Fixtures.sampleRTF),
                     sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))
    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil,
                     at: Date(timeIntervalSince1970: 3))
    return (store, dir)
}

@MainActor
@Test func emptyQueryReturnsEverythingNewestFirst() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let items = Store.filter(try store.allItems(), matching: "", kind: nil)
    #expect(items.count == 3)
    #expect(items[0].kind == .image)
}

@MainActor
@Test func searchIsCaseInsensitiveAndMatchesThePlainTextOfFormattedItems() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let items = Store.filter(try store.allItems(), matching: "WORLD", kind: nil)
    #expect(items.count == 2)
    #expect(items.allSatisfy { $0.kind != .image })
}

@MainActor
@Test func kindFilterNarrowsToOneCategory() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    #expect(Store.filter(try store.allItems(), matching: "", kind: .image).count == 1)
    // Both text rows are `.text` now — one of them simply carries formatting.
    #expect(Store.filter(try store.allItems(), matching: "", kind: .text).count == 2)
    #expect(Store.filter(try store.allItems(), matching: "", kind: .link).isEmpty)
}

@MainActor
@Test func searchAndKindFilterCombine() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    #expect(Store.filter(try store.allItems(), matching: "world", kind: .text).count == 2)
    #expect(Store.filter(try store.allItems(), matching: "nothing", kind: .text).isEmpty)
}

@MainActor
@Test func deleteRemovesTheRowAndItsImageFile() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let image = try #require(Store.filter(try store.allItems(), matching: "", kind: .image).first)
    let filename = try #require(image.imageFilename)
    try store.delete(image)

    #expect(Store.filter(try store.allItems(), matching: "", kind: .image).isEmpty)
    #expect(try store.imageStore.existingFilenames().contains(filename) == false)
}
