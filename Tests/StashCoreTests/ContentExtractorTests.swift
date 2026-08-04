import AppKit
import Foundation
import Testing
@testable import StashCore

@MainActor
@Test func extractsPlainText() {
    let pasteboard = FakePasteboard()
    pasteboard.setText("hello")

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.text("hello")))
}

@MainActor
@Test func prefersRichTextOverPlainText() {
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .string: Data(Fixtures.sampleRTFPlainText.utf8),
        .rtf: Fixtures.sampleRTF,
    ])

    let result = ContentExtractor.extract(from: pasteboard)
    #expect(result == .captured(.richText(rtf: Fixtures.sampleRTF, plain: Fixtures.sampleRTFPlainText)))
}

@MainActor
@Test func prefersImageOverEverythingElse() {
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .string: Data("ignored".utf8),
        .rtf: Fixtures.sampleRTF,
        .png: Fixtures.onePixelPNG,
    ])

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.image(png: Fixtures.onePixelPNG)))
}

@MainActor
@Test func htmlWithoutRTFIsCapturedAsRichText() {
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .string: Data("Bold thing".utf8),
        .html: Data("<p><b>Bold thing</b></p>".utf8),
    ])

    guard case .captured(let content) = ContentExtractor.extract(from: pasteboard),
          case .richText(_, let plain) = content.payload else {
        Issue.record("expected HTML to be captured as rich text")
        return
    }
    #expect(plain.contains("Bold thing"))
}

@MainActor
@Test func rtfWinsOverHTMLWhenBothArePresent() {
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .rtf: Fixtures.sampleRTF,
        .html: Data("<p>different</p>".utf8),
    ])

    #expect(ContentExtractor.extract(from: pasteboard)
            == .captured(.richText(rtf: Fixtures.sampleRTF, plain: Fixtures.sampleRTFPlainText)))
}

@MainActor
@Test func emptyPasteboardYieldsEmpty() {
    #expect(ContentExtractor.extract(from: FakePasteboard()) == .empty)
}

@MainActor
@Test func whitespaceOnlyTextIsTreatedAsEmpty() {
    let pasteboard = FakePasteboard()
    pasteboard.setText("   \n\t ")

    #expect(ContentExtractor.extract(from: pasteboard) == .empty)
}

@MainActor
@Test func oversizedImageIsRejectedRatherThanStored() {
    let pasteboard = FakePasteboard()
    pasteboard.set([.png: Fixtures.onePixelPNG])

    let result = ContentExtractor.extract(from: pasteboard, maxImageBytes: 1)
    #expect(result == .imageTooLarge(byteCount: Fixtures.onePixelPNG.count))
}

@MainActor
@Test func tiffIsConvertedToPNG() throws {
    let image = NSImage(size: NSSize(width: 1, height: 1))
    image.lockFocus()
    NSColor.green.drawSwatch(in: NSRect(x: 0, y: 0, width: 1, height: 1))
    image.unlockFocus()
    let tiff = try #require(image.tiffRepresentation)

    let pasteboard = FakePasteboard()
    pasteboard.set([.tiff: tiff])

    guard case .captured(let content) = ContentExtractor.extract(from: pasteboard),
          case .image(let png) = content.payload else {
        Issue.record("expected an image capture")
        return
    }
    #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))   // PNG magic number
}
