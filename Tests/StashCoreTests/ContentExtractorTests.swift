import AppKit
import Foundation
@testable import StashCore
import Testing

@MainActor
@Test func extractsPlainText() {
    let pasteboard = FakePasteboard()
    pasteboard.setText("hello")

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.text("hello")))
}

@MainActor
@Test func formattingIsAttachedToTextRatherThanBecomingItsOwnCategory() {
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .string: Data(Fixtures.sampleRTFPlainText.utf8),
        .rtf: Fixtures.sampleRTF,
    ])

    guard case let .captured(content) = ContentExtractor.extract(from: pasteboard) else {
        Issue.record("expected a capture")
        return
    }
    #expect(content.kind == .text)
    #expect(content.previewText == Fixtures.sampleRTFPlainText)
    #expect(content.rtfData == Fixtures.sampleRTF)
}

@MainActor
@Test func htmlDoesNotHijackAPlainTextCopy() {
    // Browsers, Slack and editors put `public.html` on the pasteboard for essentially
    // every copy. Reading HTML before plain text funnelled the whole history into one
    // category; the plain string must win, with the HTML kept only as formatting.
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .string: Data("Bold thing".utf8),
        .html: Data("<p><b>Bold thing</b></p>".utf8),
    ])

    guard case let .captured(content) = ContentExtractor.extract(from: pasteboard) else {
        Issue.record("expected a capture")
        return
    }
    #expect(content.kind == .text)
    #expect(content.previewText == "Bold thing")
    #expect(content.rtfData != nil)
}

@MainActor
@Test func oversizedHTMLIsCapturedAsPlainTextWithoutConversion() {
    let pasteboard = FakePasteboard()
    let huge = "<p>" + String(repeating: "x", count: ContentExtractor.maxHTMLConversionBytes) + "</p>"
    pasteboard.set([
        .string: Data("short plain".utf8),
        .html: Data(huge.utf8),
    ])

    guard case let .captured(content) = ContentExtractor.extract(from: pasteboard) else {
        Issue.record("expected a capture")
        return
    }
    #expect(content.kind == .text)
    #expect(content.rtfData == nil)
}

@MainActor
@Test func textIsPreferredOverImage() {
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .string: Data("screenshot text".utf8),
        .png: Fixtures.onePixelPNG,
    ])

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.text("screenshot text")))

    // Image is captured only when no plain text is available.
    let imageOnly = FakePasteboard()
    imageOnly.set([.png: Fixtures.onePixelPNG])

    #expect(ContentExtractor.extract(from: imageOnly) == .captured(.image(png: Fixtures.onePixelPNG)))
}

@MainActor
@Test func htmlOnlyImageCopyIsCapturedAsAnImage() {
    // An <img> copied from a page carries HTML (alt text at best) and no plain text.
    // It must not be filed as text.
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .html: Data("<img src=\"x.png\" alt=\"\">".utf8),
        .png: Fixtures.onePixelPNG,
    ])

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.image(png: Fixtures.onePixelPNG)))
}

@MainActor
@Test func rtfWinsOverHTMLAsTheFormattingFlavour() {
    let pasteboard = FakePasteboard()
    pasteboard.set([
        .rtf: Fixtures.sampleRTF,
        .html: Data("<p>different</p>".utf8),
    ])

    guard case let .captured(content) = ContentExtractor.extract(from: pasteboard) else {
        Issue.record("expected a capture")
        return
    }
    #expect(content.rtfData == Fixtures.sampleRTF)
    #expect(content.previewText == Fixtures.sampleRTFPlainText)
}

// MARK: - Links

@MainActor
@Test func urlsAreCapturedAsLinks() {
    let pasteboard = FakePasteboard()
    pasteboard.setText("https://example.com/page?q=1")

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.link("https://example.com/page?q=1")))
}

@MainActor
@Test func schemelessHostsAreLinksToo() {
    let pasteboard = FakePasteboard()
    pasteboard.setText("www.example.com")

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.link("www.example.com")))
}

@Test func linkDetectionIsStrict() {
    #expect(ContentExtractor.isLink("https://example.com"))
    #expect(ContentExtractor.isLink("mailto:someone@example.com"))
    #expect(ContentExtractor.isLink("example.com/a/b"))

    // A sentence that merely contains a link is still text.
    #expect(!ContentExtractor.isLink("see https://example.com for more"))
    #expect(!ContentExtractor.isLink("hello"))
    #expect(!ContentExtractor.isLink("3.14"))
    #expect(!ContentExtractor.isLink("file:///etc/hosts"))
    #expect(!ContentExtractor.isLink(""))
}

// MARK: - Colors

@MainActor
@Test func hexStringsAreCapturedAsColors() {
    let pasteboard = FakePasteboard()
    pasteboard.setText("#ff00aa")

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.color(hex: "#FF00AA")))
}

@MainActor
@Test func shortHexIsExpanded() {
    let pasteboard = FakePasteboard()
    pasteboard.setText("#f0a")

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.color(hex: "#FF00AA")))
}

@MainActor
@Test func aRealColorOnThePasteboardIsCaptured() {
    let pasteboard = FakePasteboard()
    pasteboard.setColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.color(hex: "#FF0000")))
}

@Test func hexParsingRejectsNonColors() {
    #expect(ContentExtractor.hexString(fromLiteral: "#abcdef") == "#ABCDEF")
    #expect(ContentExtractor.hexString(fromLiteral: "abcdef") == "#ABCDEF")
    #expect(ContentExtractor.hexString(fromLiteral: "#12345") == nil)
    #expect(ContentExtractor.hexString(fromLiteral: "#gggggg") == nil)
    #expect(ContentExtractor.hexString(fromLiteral: "hello") == nil)
}

@Test func hexParsingKeepsNumericCodesAsText() {
    // Six- and eight-digit one-time passcodes are valid hex by accident.
    // Without a `#` they must stay text, or every OTP lands under Colors.
    #expect(ContentExtractor.hexString(fromLiteral: "428913") == nil)
    #expect(ContentExtractor.hexString(fromLiteral: "123456") == nil)
    #expect(ContentExtractor.hexString(fromLiteral: "12345678") == nil)
    #expect(ContentExtractor.hexString(fromLiteral: "007") == nil)

    // An explicit `#` is still honoured, even when all-numeric.
    #expect(ContentExtractor.hexString(fromLiteral: "#123456") == "#123456")
    #expect(ContentExtractor.hexString(fromLiteral: "#007") == "#000077")

    // A single hex letter is enough to read a bare literal as a colour.
    #expect(ContentExtractor.hexString(fromLiteral: "42891a") == "#42891A")
}

// MARK: - Files

@MainActor
@Test func fileURLsBeatThePlainTextPathTheyComeWith() {
    // A Finder copy puts the path on as a string as well; the file identity is the
    // more useful of the two.
    let pasteboard = FakePasteboard()
    pasteboard.setFiles(["/tmp/one.txt", "/tmp/two.txt"])

    #expect(ContentExtractor.extract(from: pasteboard)
        == .captured(.file(paths: ["/tmp/one.txt", "/tmp/two.txt"])))
}

@MainActor
@Test func aFilePathContainingALineBreakIsNotCaptured() {
    // Stored newline-joined, this would replay as `/tmp/a` and `/etc/passwd`.
    let pasteboard = FakePasteboard()
    pasteboard.setFiles(["/tmp/a\n/etc/passwd"])

    #expect(ContentExtractor.extract(from: pasteboard) == .empty)
}

// MARK: - Empty and oversized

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
@Test func imageWiderThanTheDimensionLimitIsRejectedBeforeDecoding() {
    let wide = Fixtures.makePNG(width: ContentExtractor.maxImagePixelDimension + 1, height: 1,
                                red: 0, green: 0, blue: 0)
    let pasteboard = FakePasteboard()
    pasteboard.set([.png: wide])

    #expect(ContentExtractor.extract(from: pasteboard) == .imageTooLarge(byteCount: wide.count))
}

@MainActor
@Test func imageOverThePixelAreaLimitIsRejectedEvenWhenEachSideFits() {
    // A real 100 MP image is too heavy for a unit test, and ImageIO will not report
    // the size of a forged header that has no pixel data behind it, so the limit is
    // lowered instead: a 4×4 image is 16 px, over a 15 px allowance.
    let png = Fixtures.makePNG(width: 4, height: 4, red: 0, green: 1, blue: 0)
    let pasteboard = FakePasteboard()
    pasteboard.set([.png: png])

    #expect(ContentExtractor.extract(from: pasteboard, maxImagePixelArea: 15)
        == .imageTooLarge(byteCount: png.count))
    #expect(ContentExtractor.extract(from: pasteboard, maxImagePixelArea: 64 * 64)
        == .captured(.image(png: png)))
}

@MainActor
@Test func unreadableImageDataIsRejectedRatherThanStored() {
    let pasteboard = FakePasteboard()
    pasteboard.set([.png: Data("not an image".utf8)])

    #expect(ContentExtractor.extract(from: pasteboard) == .empty)
}

@MainActor
@Test func everyFrameCountsTowardTheAreaLimit() throws {
    // An NSImage with 1x and 2x representations serialises to a two-frame TIFF, so
    // multi-frame images are ordinary; what matters is their combined size.
    let frame = try #require(NSBitmapImageRep(data: Fixtures.onePixelPNG)?.cgImage)
    let frameArea = frame.width * frame.height
    let output = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(output, "public.tiff" as CFString, 2, nil))
    CGImageDestinationAddImage(destination, frame, nil)
    CGImageDestinationAddImage(destination, frame, nil)
    #expect(CGImageDestinationFinalize(destination))

    let pasteboard = FakePasteboard()
    pasteboard.set([.tiff: output as Data])

    // Each frame fits on its own; the two together do not.
    #expect(ContentExtractor.extract(from: pasteboard, maxImagePixelArea: frameArea * 2 - 1)
        == .imageTooLarge(byteCount: output.length))
    guard case .captured(let content) = ContentExtractor.extract(from: pasteboard),
          case .image = content.payload
    else {
        Issue.record("expected a small two-frame image to be captured")
        return
    }
}

@MainActor
@Test func oversizedRTFIsCapturedAsPlainTextWithoutFormatting() {
    let pasteboard = FakePasteboard()
    let huge = "{\\rtf1 " + String(repeating: "x", count: ContentExtractor.maxRTFBytes) + "}"
    pasteboard.set([
        .string: Data("short plain".utf8),
        .rtf: Data(huge.utf8),
    ])

    #expect(ContentExtractor.extract(from: pasteboard) == .captured(.text("short plain")))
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

    guard case let .captured(content) = ContentExtractor.extract(from: pasteboard),
          case let .image(png) = content.payload
    else {
        Issue.record("expected an image capture")
        return
    }
    #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47])) // PNG magic number
}

// MARK: - Dedupe

@MainActor
@Test func sameTextCopiedPlainAndFormattedDedupesToOneHash() {
    // HTML→RTF conversion is not byte-stable, so hashing the RTF produced duplicate
    // rows for content the user considers identical.
    let plain = CapturedContent.text("Bold thing")
    let formatted = CapturedContent.text("Bold thing", rtf: Fixtures.sampleRTF)

    #expect(plain.contentHash == formatted.contentHash)
}
