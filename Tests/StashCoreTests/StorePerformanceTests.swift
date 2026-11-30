import Foundation
import SwiftData
import Testing
@testable import StashCore

/// Load test of the store at 10,000 text items plus 300 images — five times the
/// largest history the app allows. Skipped unless `STASH_PERF=1`; see README › Testing.
/// Ceilings are several times the measured numbers, to catch regressions, not noise.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["STASH_PERF"] == "1"))
func storeHandlesTenThousandItems() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let container = try Store.container(at: dir.appending(path: "Stash.store"))
    let store = Store(container: container, imageStore: try ImageStore(directory: dir.appending(path: "images")))
    store.itemCap = 100_000
    let now = Date()

    for index in 0..<300 {
        // Two channels, so no two of the 300 quantise to the same PNG and dedupe.
        let png = Fixtures.makePNG(width: 8, height: 8, red: Double(index % 17) / 16,
                                   green: Double(index / 17) / 17, blue: 0.4)
        try store.record(.image(png: png), sourceBundleID: nil, at: now.addingTimeInterval(-Double(index)))
    }

    // Bulk insert through a second context with one save, which is far faster than
    // 10,000 `record()` calls. Done before `store` reads anything: its display list
    // only follows its own writes.
    let bulk = ModelContext(container)
    for index in 0..<10_000 {
        let content = CapturedContent.text("load item \(index) lorem ipsum dolor sit amet")
        bulk.insert(ClipboardItem(
            contentHash: content.contentHash, kind: .text, text: content.previewText,
            rtfData: nil, imageFilename: nil, imageByteCount: 0, sourceBundleID: nil,
            // One item every 400 s: the history spans about 46 days.
            createdAt: now.addingTimeInterval(-400 * Double(index)),
            lastCopiedAt: now.addingTimeInterval(-400 * Double(index))
        ))
    }
    try bulk.save()

    var recordTimes: [Double] = []
    for index in 0..<20 {
        recordTimes.append(try milliseconds {
            try store.record(.text("fresh copy \(index)"), sourceBundleID: nil, at: now)
        })
    }
    let all = try store.allItems()
    #expect(all.count == 10_320)

    // Cold: a fresh store has no display list yet, so this is the SQLite fetch the
    // app pays once at launch. Every later `allItems()` is served from memory.
    let fetch = try milliseconds { _ = try Store(container: container, imageStore: store.imageStore).allItems() }
    let cached = try milliseconds { _ = try store.allItems() }
    var matches: [ClipboardItem] = []
    let search = try milliseconds { matches = Store.filter(all, matching: "ITEM 9999", kind: nil) }
    let kindFilter = try milliseconds { _ = Store.filter(all, matching: "", kind: .image) }
    #expect(matches.count == 1)

    store.itemCap = 5_000
    let cap = try milliseconds { try store.enforceItemCap() }
    #expect(try store.allItems().count == 5_000)

    store.expiryInterval = 7 * 86_400
    let expiry = try milliseconds { try store.enforceExpiry(now: now) }
    let afterExpiry = try store.allItems().count
    #expect(afterExpiry < 5_000 && afterExpiry > 1_000)

    let deleteAll = try milliseconds { try store.deleteAll() }
    #expect(try store.allItems().isEmpty)

    let recordMean = recordTimes.reduce(0, +) / Double(recordTimes.count)
    print("""
    STASH_PERF (ms) record mean \(fmt(recordMean)) max \(fmt(recordTimes.max()!)) | \
    allItems cold \(fmt(fetch)) cached \(fmt(cached)) | search \(fmt(search)) | kind filter \(fmt(kindFilter)) | \
    cap→5000 \(fmt(cap)) | expiry \(fmt(expiry)) | deleteAll \(fmt(deleteAll))
    """)

    // Measured on an M-series Mac, debug build: record 3.5, cold fetch 85, search 12,
    // cap 185, expiry 105, deleteAll 70.
    #expect(recordMean < 20)
    #expect(fetch < 400)
    #expect(cached < 5)
    #expect(search < 60)
    #expect(kindFilter < 50)
    #expect(cap < 1_000)
    #expect(expiry < 500)
    #expect(deleteAll < 500)
}

@MainActor
private func milliseconds(_ work: () throws -> Void) throws -> Double {
    let start = ContinuousClock.now
    try work()
    let elapsed = ContinuousClock.now - start
    return Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15
}

private func fmt(_ value: Double) -> String {
    String(format: "%.1f", value)
}
