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
@Test func recordingRichTextKeepsBothRTFAndPlainText() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(
        .richText(rtf: Fixtures.sampleRTF, plain: Fixtures.sampleRTFPlainText),
        sourceBundleID: nil,
        at: Date(timeIntervalSince1970: 100)
    )

    let item = try store.allItems()[0]
    #expect(item.kind == .richText)
    #expect(item.rtfData == Fixtures.sampleRTF)
    #expect(item.text == Fixtures.sampleRTFPlainText)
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
