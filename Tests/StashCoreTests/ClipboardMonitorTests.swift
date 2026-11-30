import AppKit
import Foundation
import Testing
@testable import StashCore

@MainActor
private struct Harness {
    let pasteboard = FakePasteboard()
    let store: Store
    let monitor: ClipboardMonitor
    let directory: URL
    /// Mutable box the monitor reads the "current frontmost app" from.
    final class Frontmost { var bundleID: String? = "com.apple.Safari" }
    let frontmost = Frontmost()

    init() throws {
        directory = try Fixtures.temporaryDirectory()
        let images = try ImageStore(directory: directory.appending(path: "images"))
        store = Store(container: try Store.inMemoryContainer(), imageStore: images)
        let frontmost = self.frontmost
        monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            store: store,
            frontmostBundleID: { frontmost.bundleID }
        )
    }

    func cleanUp() { try? FileManager.default.removeItem(at: directory) }
}

@MainActor
@Test func firstTickWithoutStartRecordsWhateverIsOnThePasteboard() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.setText("hello")
    let outcome = harness.monitor.tick(now: Date(timeIntervalSince1970: 1))

    #expect(outcome == .recorded(hash: CapturedContent.text("hello").contentHash))
    #expect(try harness.store.allItems().count == 1)
}

@MainActor
@Test func unchangedChangeCountDoesNothing() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.setText("hello")
    harness.monitor.tick(now: Date(timeIntervalSince1970: 1))
    let second = harness.monitor.tick(now: Date(timeIntervalSince1970: 2))

    #expect(second == .noChange)
    #expect(try harness.store.allItems().count == 1)
}

@MainActor
@Test func selfCausedChangeIsSkippedExactlyOnce() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.setText("from history")
    harness.monitor.markSelfCausedChange(harness.pasteboard.changeCount)

    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .selfCaused)
    #expect(try harness.store.allItems().isEmpty)

    // A genuinely new copy afterwards is recorded normally.
    harness.pasteboard.setText("typed by hand")
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 2))
            == .recorded(hash: CapturedContent.text("typed by hand").contentHash))
}

@MainActor
@Test func concealedContentIsNeverPersisted() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.set([
        .string: Data("hunter2".utf8),
        PrivacyFilter.concealedType: Data(),
    ])

    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .filtered(.concealed))
    #expect(try harness.store.allItems().isEmpty)
}

@MainActor
@Test func copyFromAnExcludedAppIsNotRecorded() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.monitor.filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    harness.frontmost.bundleID = "com.1password.1password"
    harness.pasteboard.setText("secret")

    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1))
            == .filtered(.excludedApp("com.1password.1password")))
    #expect(try harness.store.allItems().isEmpty)
}

@MainActor
@Test func recordedItemCarriesTheInferredSourceBundleID() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.frontmost.bundleID = "com.apple.Notes"
    harness.pasteboard.setText("note")
    harness.monitor.tick(now: Date(timeIntervalSince1970: 1))

    #expect(try harness.store.allItems()[0].sourceBundleID == "com.apple.Notes")
}

@MainActor
@Test func oversizedImageIsReportedAndNotRecorded() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    let monitor = ClipboardMonitor(
        pasteboard: harness.pasteboard,
        store: harness.store,
        frontmostBundleID: { nil },
        maxImageBytes: 1
    )
    harness.pasteboard.set([.png: Fixtures.onePixelPNG])

    #expect(monitor.tick(now: Date(timeIntervalSince1970: 1))
            == .skippedOversizedImage(byteCount: Fixtures.onePixelPNG.count))
    #expect(try harness.store.allItems().isEmpty)
}

@MainActor
@Test func startIgnoresWhatWasAlreadyOnThePasteboard() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.setText("copied before Stash launched")
    harness.monitor.start()
    defer { harness.monitor.stop() }

    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .noChange)
    #expect(try harness.store.allItems().isEmpty)

    harness.pasteboard.setText("copied after")
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 2))
            == .recorded(hash: CapturedContent.text("copied after").contentHash))
}

@MainActor
@Test func textThatLooksLikeACredentialIsNotRecorded() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.setText("export AWS_ACCESS_KEY_ID=AKIA" + "IOSFODNN7EXAMPLE")
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .filtered(.secret))
    #expect(try harness.store.allItems().isEmpty)
}

@MainActor
@Test func aCredentialInsideALinkIsNotRecorded() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.setText("https://example.com/hook?token=gh" + "p_" + String(repeating: "a1B2", count: 9))
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .filtered(.secret))
    #expect(try harness.store.allItems().isEmpty)
}

@MainActor
@Test func aCredentialInFormattedOnlyTextIsNotRecorded() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    let attributed = NSAttributedString(string: "key: AKIA" + "IOSFODNN7EXAMPLE")
    let rtf = try #require(attributed.rtf(from: NSRange(location: 0, length: attributed.length),
                                          documentAttributes: [:]))
    harness.pasteboard.set([.rtf: rtf])
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .filtered(.secret))
    #expect(try harness.store.allItems().isEmpty)
}

@MainActor
@Test func aStoreFailureIsReportedAsFailedNotEmpty() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    // A plain file where the images folder should be makes the PNG write throw.
    let images = harness.directory.appending(path: "images")
    try FileManager.default.removeItem(at: images)
    try Data().write(to: images)
    var reported = false
    harness.monitor.onError = { _ in reported = true }

    harness.pasteboard.set([.png: Fixtures.onePixelPNG])
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .failed)
    #expect(reported)
}

@MainActor
@Test func emptyPasteboardChangeIsSkipped() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.set([:])
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .skippedEmpty)
    #expect(try harness.store.allItems().isEmpty)
}
