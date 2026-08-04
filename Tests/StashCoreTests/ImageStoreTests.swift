import Foundation
import Testing
@testable import StashCore

@MainActor
@Test func writeCreatesAPNGFileAndReturnsItsName() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = try ImageStore(directory: dir.appending(path: "images"))
    let name = try store.write(png: Fixtures.onePixelPNG)

    #expect(name.hasSuffix(".png"))
    #expect(FileManager.default.fileExists(atPath: store.url(forFilename: name).path))
    #expect(store.data(forFilename: name) == Fixtures.onePixelPNG)
    #expect(store.byteCount(forFilename: name) == Fixtures.onePixelPNG.count)
}

@MainActor
@Test func deleteRemovesTheFileAndIsIdempotent() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = try ImageStore(directory: dir)
    let name = try store.write(png: Fixtures.onePixelPNG)

    try store.delete(filename: name)
    #expect(store.data(forFilename: name) == nil)
    #expect(store.byteCount(forFilename: name) == 0)
    try store.delete(filename: name)  // must not throw
}

@MainActor
@Test func existingFilenamesListsOnlyWhatWasWritten() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = try ImageStore(directory: dir)
    let a = try store.write(png: Fixtures.onePixelPNG)
    let b = try store.write(png: Fixtures.anotherPNG)

    #expect(try store.existingFilenames() == Set([a, b]))
}
