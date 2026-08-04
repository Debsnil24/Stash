import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeImageStore(budget: Int) throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    store.imageBudgetBytesOverride = budget
    return (store, dir)
}

@MainActor
@Test func imageBudgetEvictsOldestImagesFirst() throws {
    // Budget deliberately smaller than three images, larger than one.
    let oneImageSize = Fixtures.onePixelPNG.count
    let (store, dir) = try makeImageStore(budget: oneImageSize * 2 + 10)
    defer { try? FileManager.default.removeItem(at: dir) }

    let first = try store.record(.image(png: Fixtures.makePNG(width: 1, height: 1, red: 0.1, green: 0, blue: 0)),
                                 sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    let firstFile = try #require(first.imageFilename)
    try store.record(.image(png: Fixtures.makePNG(width: 1, height: 1, red: 0.2, green: 0, blue: 0)),
                     sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))
    try store.record(.image(png: Fixtures.makePNG(width: 1, height: 1, red: 0.3, green: 0, blue: 0)),
                     sourceBundleID: nil, at: Date(timeIntervalSince1970: 3))

    let remaining = try store.items(matching: "", kind: .image)
    #expect(remaining.count == 2)
    #expect(remaining.contains { $0.imageFilename == firstFile } == false)
    #expect(try store.imageStore.existingFilenames().contains(firstFile) == false)
}

@MainActor
@Test func pinnedImagesAreExemptFromTheImageBudget() throws {
    let oneImageSize = Fixtures.onePixelPNG.count
    let (store, dir) = try makeImageStore(budget: oneImageSize * 2 + 10)
    defer { try? FileManager.default.removeItem(at: dir) }

    let pinned = try store.record(.image(png: Fixtures.makePNG(width: 1, height: 1, red: 0.1, green: 0, blue: 0)),
                                  sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.setPinned(true, on: pinned)
    let pinnedFile = try #require(pinned.imageFilename)

    for step in 2...6 {
        try store.record(
            .image(png: Fixtures.makePNG(width: 1, height: 1, red: CGFloat(step) / 10, green: 0, blue: 0)),
            sourceBundleID: nil,
            at: Date(timeIntervalSince1970: Double(step))
        )
    }

    #expect(try store.items(matching: "", kind: .image).contains { $0.imageFilename == pinnedFile })
    #expect(try store.imageStore.existingFilenames().contains(pinnedFile))
}

@MainActor
@Test func totalImageBytesCountsOnlyImageRows() throws {
    let (store, dir) = try makeImageStore(budget: Int.max)
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("no bytes"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))

    #expect(try store.totalImageBytes() == Fixtures.onePixelPNG.count)
}
