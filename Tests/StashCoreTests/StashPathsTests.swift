import Foundation
import Testing
@testable import StashCore

@Test func supportDirectoryIsNamedStashUnderBase() {
    let base = URL(fileURLWithPath: "/tmp/base", isDirectory: true)
    #expect(StashPaths.supportDirectory(base: base).lastPathComponent == "Stash")
}

@Test func storeAndImagesPathsMatchSpec() {
    let support = URL(fileURLWithPath: "/tmp/base/Stash", isDirectory: true)
    #expect(StashPaths.storeURL(in: support).lastPathComponent == "Stash.store")
    #expect(StashPaths.imagesDirectory(in: support).lastPathComponent == "images")
}

@Test func corruptStoreNameEmbedsTheDate() {
    var components = DateComponents()
    components.year = 2026
    components.month = 7
    components.day = 28
    let date = Calendar(identifier: .gregorian).date(from: components)!
    #expect(StashPaths.corruptStoreName(for: date) == "Stash-corrupt-2026-07-28")
}
