import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeReconcileStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    return (Store(container: try Store.inMemoryContainer(), imageStore: images), dir)
}

@MainActor
@Test func reconcileRemovesRowsWhoseImageFileIsGone() throws {
    let (store, dir) = try makeReconcileStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let item = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date())
    let filename = try #require(item.imageFilename)
    try store.imageStore.delete(filename: filename)   // simulate a file lost outside the app

    let report = try Reconciler.reconcile(store: store)

    #expect(report.removedRows == 1)
    #expect(try store.allItems().isEmpty)
}

@MainActor
@Test func reconcileDeletesFilesWithNoRow() throws {
    let (store, dir) = try makeReconcileStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let orphan = try store.imageStore.write(png: Fixtures.onePixelPNG)

    let report = try Reconciler.reconcile(store: store)

    #expect(report.deletedFiles == 1)
    #expect(try store.imageStore.existingFilenames().contains(orphan) == false)
}

@MainActor
@Test func reconcileLeavesHealthyRowsAndFilesAlone() throws {
    let (store, dir) = try makeReconcileStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.text("plain"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))

    let report = try Reconciler.reconcile(store: store)

    #expect(report == ReconciliationReport(removedRows: 0, deletedFiles: 0))
    #expect(try store.allItems().count == 2)
}

@MainActor
@Test func reconcileNeverDeletesAPinnedItemsFile() throws {
    let (store, dir) = try makeReconcileStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let item = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date())
    try store.setPinned(true, on: item)
    let filename = try #require(item.imageFilename)

    _ = try Reconciler.reconcile(store: store)

    #expect(try store.imageStore.existingFilenames().contains(filename))
}
