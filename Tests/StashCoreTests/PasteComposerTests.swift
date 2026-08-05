import Foundation
@testable import StashCore
import Testing

@MainActor
private func makeComposerStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    return (store, dir)
}

@MainActor
@Test func multiPasteUsesCopyOrderNotListOrder() throws {
    let (store, dir) = try makeComposerStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("alpha"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.text("beta"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))
    try store.record(.text("gamma"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 3))

    // The panel lists newest first; the paste has to come back out in the order the
    // items were originally copied.
    let listed = try store.allItems()
    #expect(listed.map(\.text) == ["gamma", "beta", "alpha"])

    let plan = PasteComposer.plan(for: listed)
    #expect(plan.payload == .text("alpha\nbeta\ngamma"))
    #expect(plan.skippedImageCount == 0)
}

@MainActor
@Test func multiPasteJoinsMixedTextKindsAsPlainText() throws {
    let (store, dir) = try makeComposerStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("note", rtf: Fixtures.sampleRTF), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.link("https://example.com"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))
    try store.record(.color(hex: "#FF00AA"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 3))

    let plan = PasteComposer.plan(for: try store.allItems())
    #expect(plan.payload == .text("note\nhttps://example.com\n#FF00AA"))
}

@MainActor
@Test func imagesAreSkippedAndCountedRatherThanSilentlyDropped() throws {
    let (store, dir) = try makeComposerStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("keep me"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))

    let plan = PasteComposer.plan(for: try store.allItems())
    #expect(plan.payload == .text("keep me"))
    #expect(plan.skippedImageCount == 1)
}

@MainActor
@Test func aSelectionOfOnlyImagesHasNothingToCombine() throws {
    let (store, dir) = try makeComposerStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.image(png: Fixtures.anotherPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))

    let plan = PasteComposer.plan(for: try store.allItems())
    #expect(plan.payload == .nothing)
    #expect(plan.skippedImageCount == 2)
}

@MainActor
@Test func severalFileRowsPasteAsSeveralFileURLs() throws {
    let (store, dir) = try makeComposerStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.file(paths: ["/tmp/a.txt"]), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.file(paths: ["/tmp/b.txt", "/tmp/c.txt"]), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))

    let plan = PasteComposer.plan(for: try store.allItems())
    #expect(plan.payload == .files(["/tmp/a.txt", "/tmp/b.txt", "/tmp/c.txt"]))
}

@MainActor
@Test func filesMixedWithTextFallBackToTheirPaths() throws {
    let (store, dir) = try makeComposerStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.file(paths: ["/tmp/a.txt"]), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))

    let plan = PasteComposer.plan(for: try store.allItems())
    #expect(plan.payload == .text("/tmp/a.txt\nhello"))
}

@MainActor
@Test func pinnedItemsDoNotJumpTheOrder() throws {
    let (store, dir) = try makeComposerStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let old = try store.record(.text("first"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.text("second"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))
    // Pinning sorts a row to the top of the panel; paste order must stay chronological.
    try store.setPinned(true, on: old)

    let plan = PasteComposer.plan(for: try store.allItems())
    #expect(plan.payload == .text("first\nsecond"))
}
