import AppKit
import Foundation
@testable import StashCore
import Testing

@Test func rowPreviewIsBoundedRegardlessOfInputSize() {
    // The size that pegged the main thread at 100% from launch.
    let huge = String(repeating: "a", count: 300_325)
    let preview = TextPreview.singleLine(huge)

    #expect(preview.count == TextPreview.rowLimit)
}

@Test func rowPreviewCollapsesWhitespaceAndTrims() {
    #expect(TextPreview.singleLine("  one\ntwo\tthree\r\n ") == "one two three")
}

@Test func rowPreviewLeavesShortTextAlone() {
    #expect(TextPreview.singleLine("hello") == "hello")
}

@Test func rowPreviewBoundsBeforeTransformingNotAfter() {
    // A string whose newlines all sit past the limit: if the implementation replaced
    // first and trimmed to length after, it would have walked the whole string.
    let text = String(repeating: "x", count: 500) + String(repeating: "\n", count: 100_000)
    let preview = TextPreview.singleLine(text, limit: 10)

    #expect(preview == "xxxxxxxxxx")
}

@Test func boundedTextReportsTruncationAndFullLength() {
    let text = String(repeating: "b", count: 50_000)
    let bounded = TextPreview.bounded(text, limit: 1000)

    #expect(bounded.text.count == 1000)
    #expect(bounded.isTruncated)
    #expect(bounded.fullCount == 50_000)
}

@Test func boundedTextPassesShortTextThroughWithoutCounting() {
    let bounded = TextPreview.bounded("short", limit: 1000)

    #expect(bounded.text == "short")
    #expect(!bounded.isTruncated)
    // Not counted: the common case must not pay for a full pass over the string.
    #expect(bounded.fullCount == nil)
}

@Test func boundedTextHandlesExactlyTheLimit() {
    let text = String(repeating: "c", count: 100)
    let bounded = TextPreview.bounded(text, limit: 100)

    #expect(bounded.text == text)
    #expect(!bounded.isTruncated)
}

@MainActor
@Test func aHugeItemDoesNotProduceAHugePreview() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)

    // Storing the whole thing is correct — a clipboard manager has to hold a copied
    // file. Only what reaches the UI is bounded.
    let huge = String(repeating: "z", count: 300_325)
    try store.record(.text(huge), sourceBundleID: nil, at: Date())

    let item = try store.allItems()[0]
    #expect(item.text?.count == 300_325)
    #expect(TextPreview.singleLine(item.text ?? "").count == TextPreview.rowLimit)
}

private func rtf(_ attributed: NSAttributedString) -> Data {
    attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:])!
}

@Test func formattedPreviewDropsLinks() throws {
    let source = NSAttributedString(
        string: "Your bank",
        attributes: [.link: URL(string: "https://attacker.example")!]
    )
    let preview = try #require(TextPreview.formatted(rtf: rtf(source)))

    #expect(preview.text.string == "Your bank")
    var linkFound = false
    preview.text.enumerateAttribute(.link, in: NSRange(location: 0, length: preview.text.length)) { value, _, _ in
        if value != nil { linkFound = true }
    }
    #expect(!linkFound)
}

@Test func formattedPreviewIsBoundedLikePlainText() throws {
    let long = NSAttributedString(string: String(repeating: "y", count: 50))
    let preview = try #require(TextPreview.formatted(rtf: rtf(long), limit: 10))
    #expect(preview.text.length == 10)
    #expect(preview.isTruncated)

    let short = try #require(TextPreview.formatted(rtf: rtf(long), limit: 50))
    #expect(!short.isTruncated)
}
