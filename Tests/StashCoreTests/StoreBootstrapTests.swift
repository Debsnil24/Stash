import Foundation
import Testing
@testable import StashCore

@MainActor
@Test func bootstrapOpensAFreshStoreCleanly() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let (store, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: Date())

    #expect(outcome == .opened)
    #expect(try store.allItems().isEmpty)
}

@MainActor
@Test func bootstrapReopensAnExistingStoreWithItsData() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    do {
        let (store, _) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
        try store.record(.text("persisted"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    }

    let (reopened, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: Date())
    #expect(outcome == .opened)
    #expect(try reopened.allItems().map(\.text) == ["persisted"])
}

@MainActor
@Test func corruptStoreIsMovedAsideAndAFreshOneStarts() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    // Write garbage where the SQLite database belongs.
    let storeURL = StashPaths.storeURL(in: dir)
    var garbage = Data("SQLite format 3\0".utf8)
    garbage.append(Data(repeating: 0, count: 4095))
    try garbage.write(to: storeURL)

    var components = DateComponents()
    components.year = 2026
    components.month = 7
    components.day = 28
    let date = Calendar(identifier: .gregorian).date(from: components)!

    let (store, outcome) = try StoreBootstrap.open(supportDirectory: dir, now: date)

    guard case .recovered(let movedTo) = outcome else {
        Issue.record("expected recovery, got \(outcome)")
        return
    }
    #expect(movedTo.lastPathComponent == "Stash-corrupt-2026-07-28")
    #expect(FileManager.default.fileExists(atPath: movedTo.path))
    #expect(try store.allItems().isEmpty)

    // And the fresh store works.
    try store.record(.text("after recovery"), sourceBundleID: nil, at: date)
    #expect(try store.allItems().count == 1)
}
