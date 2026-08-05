# Stash Clipboard Manager Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build Stash, a macOS clipboard history manager that captures text, rich text and images, and pastes a selected item back into the previously focused app via a ⌘⇧V panel.

**Architecture:** A Swift Package with two targets. `StashCore` is a library holding all pure, testable logic — pasteboard content extraction, privacy filtering, content hashing, the SwiftData model, and the `Store` (cap, pinning, search, image budget). `Stash` is an executable target holding everything that cannot be unit-tested — the non-activating `NSPanel`, the Carbon global hotkey, the synthesised ⌘V, the SwiftUI views and the menu bar item. The boundary exists so that ~80% of the behaviour is driven by tests against a fake pasteboard and an in-memory database.

**Tech Stack:** Swift 6 (language mode v6), SwiftUI, SwiftData, AppKit, Carbon (`RegisterEventHotKey`), CoreGraphics (`CGEvent`), CryptoKit (SHA-256), Swift Testing (`import Testing`). Swift Package Manager — **no `.xcodeproj`**. No third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-07-28-clipboard-manager-design.md`

---

## Global Constraints

Every task's requirements implicitly include this section.

**Environment**

- macOS 26.5.2, Apple Silicon. Xcode 26.6, Swift 6.3.3.
- Deployment target **macOS 26** (Liquid Glass requires it). `platforms: [.macOS("26.0")]`.
- **No third-party dependencies.** `Package.swift` has an empty `dependencies:` array and it stays empty.

**Build & test**

- The project is a Swift Package. **Never create or edit an `.xcodeproj`/`.pbxproj`.**
- Package manifest header is exactly `// swift-tools-version: 6.0`. Swift 6 language mode is the default at this tools version; do not add `swiftLanguageModes:`.
- **The test command in this plan is always `swift test --filter <testFunctionName>`.** Never `xcodebuild test`. Run it from the repository root.
- Tests use Swift Testing: `import Testing`, `@Test func name() { #expect(...) }`. Not XCTest.

**Concurrency posture (Swift 6 enforces this — code that ignores it will not compile)**

- `Store`, `ImageStore`, `ClipboardMonitor`, `SettingsStore`, `PanelController`, `HotkeyManager`, `PasteCoordinator` are all **`@MainActor`**.
- `ModelContainer` and `ModelContext` are created and used **only on the main actor**. `ClipboardItem` instances never cross an actor boundary.
- Every test function that touches those types is annotated `@MainActor`.
- Pure value types (`CapturedContent`, `PrivacyFilter`, `AppSettings`, `ItemKind`) are `Sendable` and actor-agnostic.

**Verbatim spec values — use these exact numbers**

- Poll interval: **0.2 s**.
- Item cap: **500 unpinned items**, oldest by last-copied evicted first. **Pinned items are exempt.**
- Image budget: **500 MB** (`500 * 1024 * 1024` bytes), oldest image files evicted first. **Pinned items are exempt.**
- Per-item image limit: **32 MB** (`32 * 1024 * 1024` bytes). Larger images are skipped, with a logged reason.
- Type preference when reading the pasteboard: **plain text → rich text (RTF/HTML) → image**.
  Screenshots and other content often carry both image and text on the pasteboard; text is preferred so
  those items land in the right category (Text / Rich Text) instead of Image. Image is captured only
  when no text is available (pure screenshots, copied images from Preview, etc.).
- Default hotkey **⌘⇧V**; recommended alternative **⌥⌘V**. User-configurable.
- Storage: `~/Library/Application Support/Stash/Stash.store` and `~/Library/Application Support/Stash/images/<uuid>.png`.
- Corrupt database is moved aside to `Stash-corrupt-<yyyy-MM-dd>`.
- Privacy markers to skip: `org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`.
- Exclude list is keyed on **bundle identifier**, never display name.

**Behavioural invariants**

- **⌘V is never intercepted.** The app installs no event tap on ⌘V and registers no hotkey on ⌘V. It only _synthesises_ ⌘V after a user picks an item.
- The app exclude list is **best-effort** (source app is inferred from `NSWorkspace.shared.frontmostApplication`). Any UI copy describing it must say so; never present it as a guarantee.
- Rejected content is dropped in memory and never written to disk.
- SwiftData **schema versioning is enabled from v1**.

**Commit rules**

- Commit after every task, using the exact `git commit -m` text given in the task.
- **Never add `Co-Authored-By`, "Generated with Claude", or any AI attribution line to a commit message.** (User's global instructions.)

**Observation macro gotchas (bite in Tasks 9, 11, 12)**

- `@Observable` rewrites stored properties into computed accessors. **`didSet`/`willSet` observers and `lazy` stored properties do not survive that rewrite.** Drive side effects from the view via `.onChange`, and mark any `lazy` property `@ObservationIgnored`.

**Panel keyboard navigation gotcha (Task 12)**

- `.onKeyPress` on a SwiftUI `View` does **not** fire when a focused `TextField` is consuming arrow/return/escape keys. The local event monitor (`NSEvent.addLocalMonitorForEvents`) in `PanelController` is the primary keyboard-navigation path, not a fallback. It is installed on panel `onAppear` and removed on `onDisappear`.

**Scope**

- Files and folders, sync, snippets, OCR, text transforms, multiple boards, export, analytics and auto-update are **out of scope**. Do not build them.

---

## File Structure

```
Package.swift                             SPM manifest, two targets + one test target
Resources/Info.plist                      app bundle plist (LSUIElement, bundle id, min OS)
scripts/make-app.sh                       assembles + ad-hoc signs Stash.app from swift build output

Sources/StashCore/
  StashPaths.swift            support/store/images URLs, corrupt-store naming
  ContentHasher.swift         SHA-256 hex hashing of Data and String
  ItemKind.swift              text | richText | image
  CapturedContent.swift       value type produced by extraction, consumed by Store
  ImageStore.swift            image file write/read/delete/enumerate on disk
  ClipboardItem.swift         @Model row
  StashSchema.swift           VersionedSchema v1 + SchemaMigrationPlan
  Store.swift                 container, record/dedupe, cap, search, pin, image budget
  StoreBootstrap.swift        open-or-recover-from-corruption
  Reconciler.swift            launch-time row↔file reconciliation
  PasteboardReading.swift     protocol + SystemPasteboard wrapper over NSPasteboard
  ContentExtractor.swift      type preference, per-item image limit
  PrivacyFilter.swift         concealed/transient markers + bundle-ID exclusion
  ClipboardMonitor.swift      polling loop, self-caused change skip, wiring
  AppSettings.swift           Codable settings value + SettingsStore (JSON on disk)

Sources/Stash/
  StashApp.swift              @main App, MenuBarExtra, dependency wiring
  AppModel.swift              observable glue between Store and the views
  HotkeyManager.swift         Carbon RegisterEventHotKey + conflict reporting
  PanelController.swift       NSPanel .nonactivatingPanel, show/hide, focus capture
  Paster.swift                Accessibility check + synthesised ⌘V
  PasteCoordinator.swift      write to pasteboard, mark self-caused, restore focus, paste
  Views/PanelView.swift       search field, category tabs, item list, keyboard nav
  Views/ItemRow.swift         one row (text preview / image thumbnail / pin toggle)
  Views/SettingsView.swift    hotkey recorder, exclude list editor
  Views/PanelBackground.swift material background (NSVisualEffectView wrapper, then Liquid Glass)

Tests/StashCoreTests/
  FakePasteboard.swift        in-memory PasteboardReading for tests
  Fixtures.swift              tiny PNG data, sample RTF
  StashPathsTests.swift
  ContentHasherTests.swift
  ImageStoreTests.swift
  StoreRecordTests.swift
  StoreCapTests.swift
  StoreSearchTests.swift
  StoreImageBudgetTests.swift
  ContentExtractorTests.swift
  PrivacyFilterTests.swift
  ClipboardMonitorTests.swift
  SettingsStoreTests.swift
  ReconcilerTests.swift
  StoreBootstrapTests.swift
```

Files that change together live together: everything about a stored row (model, schema, store, bootstrap, reconciler) is in `StashCore` next to each other; everything that needs AppKit is confined to `Sources/Stash`.

---

## Task Ordering & Manual-Test Reality

Tasks 1–8 and 14 are fully unit-tested. Tasks 9–13 and 15 touch global hotkeys, focus behaviour, Accessibility and appearance — per spec §7 these **cannot be meaningfully automated**. Those tasks give a concrete manual verification script instead of a fake `Expected: PASS`. Do not invent unit tests for them.

---

### Task 1: Package scaffold, paths, content hashing

**Files:**

- Create: `Package.swift`
- Create: `Sources/StashCore/StashPaths.swift`
- Create: `Sources/StashCore/ContentHasher.swift`
- Create: `Sources/Stash/StashApp.swift` (placeholder so the executable target compiles)
- Test: `Tests/StashCoreTests/StashPathsTests.swift`
- Test: `Tests/StashCoreTests/ContentHasherTests.swift`

**Interfaces:**

- Consumes: nothing.
- Produces:
  - `enum StashPaths` with `static func supportDirectory(base: URL) -> URL`, `static func defaultBaseDirectory() throws -> URL`, `static func storeURL(in support: URL) -> URL`, `static func imagesDirectory(in support: URL) -> URL`, `static func corruptStoreName(for date: Date) -> String`
  - `enum ContentHasher` with `static func hash(_ data: Data) -> String`, `static func hash(_ string: String) -> String`

- [ ] **Step 1: Create the package manifest**

Create `Package.swift`:

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Stash",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "StashCore", targets: ["StashCore"]),
        .executable(name: "Stash", targets: ["Stash"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "StashCore"),
        .executableTarget(name: "Stash", dependencies: ["StashCore"]),
        .testTarget(name: "StashCoreTests", dependencies: ["StashCore"]),
    ]
)
```

- [ ] **Step 2: Add a placeholder executable entry point**

The executable target needs at least one source file to build. Create `Sources/Stash/StashApp.swift`:

```swift
import SwiftUI

@main
struct StashApp: App {
    var body: some Scene {
        MenuBarExtra("Stash", systemImage: "doc.on.clipboard") {
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
    }
}
```

- [ ] **Step 3: Write the failing tests**

Create `Tests/StashCoreTests/StashPathsTests.swift`:

```swift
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
```

Create `Tests/StashCoreTests/ContentHasherTests.swift`:

```swift
import Foundation
import Testing
@testable import StashCore

@Test func sameStringHashesEqual() {
    #expect(ContentHasher.hash("hello") == ContentHasher.hash("hello"))
}

@Test func differentStringsHashDifferently() {
    #expect(ContentHasher.hash("hello") != ContentHasher.hash("hellp"))
}

@Test func hashIsSixtyFourHexCharacters() {
    let hash = ContentHasher.hash("hello")
    #expect(hash.count == 64)
    #expect(hash.allSatisfy { $0.isHexDigit && !$0.isUppercase })
}

@Test func dataAndItsUTF8StringHashIdentically() {
    #expect(ContentHasher.hash(Data("hello".utf8)) == ContentHasher.hash("hello"))
}
```

- [ ] **Step 4: Run the tests to verify they fail**

Run: `swift test --filter corruptStoreNameEmbedsTheDate`
Expected: FAIL — compile error, `cannot find 'StashPaths' in scope`.

- [ ] **Step 5: Implement `StashPaths`**

Create `Sources/StashCore/StashPaths.swift`:

```swift
import Foundation

/// Every on-disk location Stash uses. `base` is injectable so tests never touch
/// the real `~/Library/Application Support`.
public enum StashPaths {
    public static func defaultBaseDirectory() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    public static func supportDirectory(base: URL) -> URL {
        base.appending(path: "Stash", directoryHint: .isDirectory)
    }

    public static func storeURL(in support: URL) -> URL {
        support.appending(path: "Stash.store", directoryHint: .notDirectory)
    }

    public static func imagesDirectory(in support: URL) -> URL {
        support.appending(path: "images", directoryHint: .isDirectory)
    }

    public static func settingsURL(in support: URL) -> URL {
        support.appending(path: "settings.json", directoryHint: .notDirectory)
    }

    /// Destination name for a database that could not be read. Date only — a second
    /// corruption on the same day gets a numeric suffix from `StoreBootstrap` (Task 14).
    public static func corruptStoreName(for date: Date) -> String {
        let stamp = date.formatted(
            .verbatim(
                "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)",
                timeZone: .current,
                calendar: Calendar(identifier: .gregorian)
            )
        )
        return "Stash-corrupt-\(stamp)"
    }
}
```

- [ ] **Step 6: Implement `ContentHasher`**

Create `Sources/StashCore/ContentHasher.swift`:

```swift
import CryptoKit
import Foundation

/// SHA-256, rendered as lowercase hex. Used as the dedupe key for every item.
public enum ContentHasher {
    public static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func hash(_ string: String) -> String {
        hash(Data(string.utf8))
    }
}
```

- [ ] **Step 7: Run the full suite to verify it passes**

Run: `swift test`
Expected: PASS — 7 tests pass, 0 failures.

- [ ] **Step 8: Add .gitignore entries for build output**

Append to the existing `.gitignore` (do not remove what is there):

```
.build/
.swiftpm/
*.app
.xcodeproj/
*.xcworkspace/
```

- [ ] **Step 9: Commit**

```bash
git add Package.swift .gitignore Sources Tests
git commit -m "Scaffold Swift package with paths and content hashing"
```

---

### Task 2: Image file store

**Files:**

- Create: `Sources/StashCore/ImageStore.swift`
- Test: `Tests/StashCoreTests/ImageStoreTests.swift`
- Test: `Tests/StashCoreTests/Fixtures.swift`

**Interfaces:**

- Consumes: `StashPaths` (Task 1).
- Produces: `@MainActor final class ImageStore`
  - `init(directory: URL) throws` — creates the directory if absent
  - `let directory: URL`
  - `func write(png: Data) throws -> String` — returns the generated `<uuid>.png` filename
  - `func url(forFilename filename: String) -> URL`
  - `func data(forFilename filename: String) -> Data?` — `nil` if the file is missing
  - `func delete(filename: String) throws` — succeeds silently if already gone
  - `func existingFilenames() throws -> Set<String>`
  - `func byteCount(forFilename filename: String) -> Int` — `0` if missing
- Produces (tests): `enum Fixtures` with `static let onePixelPNG: Data`, `static let anotherPNG: Data`, `static let sampleRTF: Data`, `static let sampleRTFPlainText: String`, and `static func temporaryDirectory() throws -> URL`

- [ ] **Step 1: Write the shared test fixtures**

Create `Tests/StashCoreTests/Fixtures.swift`:

```swift
import AppKit
import Foundation

enum Fixtures {
    /// A real, decodable 1x1 PNG.
    static let onePixelPNG: Data = makePNG(width: 1, height: 1, red: 1, green: 0, blue: 0)
    /// A different real PNG, so its hash differs from `onePixelPNG`.
    static let anotherPNG: Data = makePNG(width: 2, height: 2, red: 0, green: 0, blue: 1)

    static let sampleRTFPlainText = "Hello rich world"

    static let sampleRTF: Data = {
        let attributed = NSAttributedString(
            string: sampleRTFPlainText,
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]
        )
        return attributed.rtf(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [:]
        )!
    }()

    static func makePNG(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> Data {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor(red: red, green: green, blue: blue, alpha: 1).drawSwatch(
            in: NSRect(x: 0, y: 0, width: width, height: height)
        )
        image.unlockFocus()
        let tiff = image.tiffRepresentation!
        let rep = NSBitmapImageRep(data: tiff)!
        return rep.representation(using: .png, properties: [:])!
    }

    /// A unique empty directory under the system temp dir. Caller deletes it.
    static func temporaryDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appending(path: "StashTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
```

- [ ] **Step 2: Write the failing tests**

Create `Tests/StashCoreTests/ImageStoreTests.swift`:

```swift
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
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `swift test --filter writeCreatesAPNGFileAndReturnsItsName`
Expected: FAIL — compile error, `cannot find 'ImageStore' in scope`.

- [ ] **Step 4: Implement `ImageStore`**

Create `Sources/StashCore/ImageStore.swift`:

```swift
import Foundation

/// Owns `~/Library/Application Support/Stash/images/`. One PNG per image item.
/// The database stores only the filename; this type owns the bytes.
@MainActor
public final class ImageStore {
    public let directory: URL
    private let fileManager = FileManager.default

    public init(directory: URL) throws {
        self.directory = directory
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func write(png: Data) throws -> String {
        let filename = "\(UUID().uuidString).png"
        try png.write(to: url(forFilename: filename), options: .atomic)
        return filename
    }

    public func url(forFilename filename: String) -> URL {
        directory.appending(path: filename, directoryHint: .notDirectory)
    }

    public func data(forFilename filename: String) -> Data? {
        try? Data(contentsOf: url(forFilename: filename))
    }

    public func byteCount(forFilename filename: String) -> Int {
        let values = try? url(forFilename: filename).resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize ?? 0
    }

    public func delete(filename: String) throws {
        let target = url(forFilename: filename)
        guard fileManager.fileExists(atPath: target.path) else { return }
        try fileManager.removeItem(at: target)
    }

    public func existingFilenames() throws -> Set<String> {
        let contents = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return Set(contents.filter { $0.pathExtension == "png" }.map(\.lastPathComponent))
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 10 tests pass, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add Sources/StashCore/ImageStore.swift Tests/StashCoreTests
git commit -m "Add image file store with atomic writes and idempotent delete"
```

---

### Task 3: Model, versioned schema, record and dedupe

**Files:**

- Create: `Sources/StashCore/ItemKind.swift`
- Create: `Sources/StashCore/CapturedContent.swift`
- Create: `Sources/StashCore/ClipboardItem.swift`
- Create: `Sources/StashCore/StashSchema.swift`
- Create: `Sources/StashCore/Store.swift`
- Test: `Tests/StashCoreTests/StoreRecordTests.swift`

**Interfaces:**

- Consumes: `ContentHasher`, `ImageStore` (Tasks 1–2).
- Produces:
  - `public enum ItemKind: String, Codable, CaseIterable, Sendable { case text, richText, image }`
  - `public struct CapturedContent: Equatable, Sendable` with `let payload: Payload`, `let contentHash: String`, `var kind: ItemKind`, `var previewText: String`; and `public enum Payload: Equatable, Sendable { case text(String); case richText(rtf: Data, plain: String); case image(png: Data) }`; plus static factories `.text(_:)`, `.richText(rtf:plain:)`, `.image(png:)` that compute the hash.
  - `@Model public final class ClipboardItem` with stored `contentHash: String`, `kindRaw: String`, `text: String?`, `rtfData: Data?`, `imageFilename: String?`, `imageByteCount: Int`, `sourceBundleID: String?`, `createdAt: Date`, `lastCopiedAt: Date`, `isPinned: Bool`; computed `var kind: ItemKind`.
  - `enum StashSchemaV1: VersionedSchema`, `enum StashMigrationPlan: SchemaMigrationPlan`.
  - `@MainActor public final class Store` with `static func inMemoryContainer() throws -> ModelContainer`, `static func container(at storeURL: URL) throws -> ModelContainer`, `init(container: ModelContainer, imageStore: ImageStore)`, `@discardableResult func record(_ content: CapturedContent, sourceBundleID: String?, at date: Date) throws -> ClipboardItem`, `func allItems() throws -> [ClipboardItem]`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/StashCoreTests/StoreRecordTests.swift`:

```swift
import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    return (store, dir)
}

@MainActor
@Test func recordingTextStoresOneRow() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("hello"), sourceBundleID: "com.apple.Safari", at: Date(timeIntervalSince1970: 100))

    let items = try store.allItems()
    #expect(items.count == 1)
    #expect(items[0].kind == .text)
    #expect(items[0].text == "hello")
    #expect(items[0].sourceBundleID == "com.apple.Safari")
    #expect(items[0].createdAt == Date(timeIntervalSince1970: 100))
    #expect(items[0].lastCopiedAt == Date(timeIntervalSince1970: 100))
}

@MainActor
@Test func recordingRichTextKeepsBothRTFAndPlainText() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(
        .richText(rtf: Fixtures.sampleRTF, plain: Fixtures.sampleRTFPlainText),
        sourceBundleID: nil,
        at: Date(timeIntervalSince1970: 100)
    )

    let item = try store.allItems()[0]
    #expect(item.kind == .richText)
    #expect(item.rtfData == Fixtures.sampleRTF)
    #expect(item.text == Fixtures.sampleRTFPlainText)
}

@MainActor
@Test func recordingImageWritesAFileAndStoresItsName() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let item = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date())

    #expect(item.kind == .image)
    let filename = try #require(item.imageFilename)
    #expect(item.imageByteCount == Fixtures.onePixelPNG.count)
    #expect(store.imageStore.data(forFilename: filename) == Fixtures.onePixelPNG)
}

@MainActor
@Test func recopyingPromotesTheExistingRowInsteadOfDuplicating() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 100))
    try store.record(.text("world"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 200))
    try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 300))

    let items = try store.allItems()
    #expect(items.count == 2)
    #expect(items[0].text == "hello")            // newest first
    #expect(items[0].lastCopiedAt == Date(timeIntervalSince1970: 300))
    #expect(items[0].createdAt == Date(timeIntervalSince1970: 100))  // original creation preserved
}

@MainActor
@Test func promotionPreservesThePinnedFlag() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let item = try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 100))
    item.isPinned = true

    try store.record(.text("hello"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 300))

    let items = try store.allItems()
    #expect(items.count == 1)
    #expect(items[0].isPinned)
}

@MainActor
@Test func promotingAnImageDoesNotWriteASecondFile() throws {
    let (store, dir) = try makeStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 100))
    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil, at: Date(timeIntervalSince1970: 200))

    #expect(try store.allItems().count == 1)
    #expect(try store.imageStore.existingFilenames().count == 1)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter recordingTextStoresOneRow`
Expected: FAIL — compile error, `cannot find 'Store' in scope`.

- [ ] **Step 3: Implement `ItemKind` and `CapturedContent`**

Create `Sources/StashCore/ItemKind.swift`:

```swift
import Foundation

public enum ItemKind: String, Codable, CaseIterable, Sendable {
    case text
    case richText
    case image

    public var displayName: String {
        switch self {
        case .text: "Text"
        case .richText: "Rich Text"
        case .image: "Image"
        }
    }
}
```

Create `Sources/StashCore/CapturedContent.swift`:

```swift
import Foundation

/// What the extractor produces and the Store consumes. Pure value type: no AppKit,
/// no database, hashable by content so dedupe is decided before anything is written.
public struct CapturedContent: Equatable, Sendable {
    public enum Payload: Equatable, Sendable {
        case text(String)
        case richText(rtf: Data, plain: String)
        case image(png: Data)
    }

    public let payload: Payload
    public let contentHash: String

    private init(payload: Payload, contentHash: String) {
        self.payload = payload
        self.contentHash = contentHash
    }

    public static func text(_ value: String) -> CapturedContent {
        CapturedContent(payload: .text(value), contentHash: ContentHasher.hash(value))
    }

    /// Rich text hashes on the RTF bytes: two snippets with identical plain text but
    /// different formatting are genuinely different clipboard items.
    public static func richText(rtf: Data, plain: String) -> CapturedContent {
        CapturedContent(payload: .richText(rtf: rtf, plain: plain), contentHash: ContentHasher.hash(rtf))
    }

    public static func image(png: Data) -> CapturedContent {
        CapturedContent(payload: .image(png: png), contentHash: ContentHasher.hash(png))
    }

    public var kind: ItemKind {
        switch payload {
        case .text: .text
        case .richText: .richText
        case .image: .image
        }
    }

    /// Text used for search and for the row preview. Images have none.
    public var previewText: String? {
        switch payload {
        case .text(let value): value
        case .richText(_, let plain): plain
        case .image: nil
        }
    }
}
```

- [ ] **Step 4: Implement the model and versioned schema**

Create `Sources/StashCore/ClipboardItem.swift`:

```swift
import Foundation
import SwiftData

@Model
public final class ClipboardItem {
    /// SHA-256 of the content. The dedupe key. Not marked `.unique` — promotion
    /// semantics (preserve `createdAt` and `isPinned`) are handled explicitly in `Store`.
    public var contentHash: String = ""
    /// Raw value of `ItemKind`. Stored as a String so fetches and filters stay simple.
    public var kindRaw: String = ItemKind.text.rawValue
    /// Plain text for `.text`, the plain rendering for `.richText`, `nil` for `.image`.
    public var text: String?
    public var rtfData: Data?
    /// `<uuid>.png` relative to the images directory. Bytes live in `ImageStore`.
    public var imageFilename: String?
    public var imageByteCount: Int = 0
    /// Best-effort: inferred from the frontmost app, not reported by NSPasteboard.
    public var sourceBundleID: String?
    /// First time this content was ever seen. Survives promotion.
    public var createdAt: Date = Date.distantPast
    /// Most recent time this content was copied. Drives ordering and eviction.
    public var lastCopiedAt: Date = Date.distantPast
    public var isPinned: Bool = false

    public init(
        contentHash: String,
        kind: ItemKind,
        text: String?,
        rtfData: Data?,
        imageFilename: String?,
        imageByteCount: Int,
        sourceBundleID: String?,
        createdAt: Date,
        lastCopiedAt: Date,
        isPinned: Bool = false
    ) {
        self.contentHash = contentHash
        self.kindRaw = kind.rawValue
        self.text = text
        self.rtfData = rtfData
        self.imageFilename = imageFilename
        self.imageByteCount = imageByteCount
        self.sourceBundleID = sourceBundleID
        self.createdAt = createdAt
        self.lastCopiedAt = lastCopiedAt
        self.isPinned = isPinned
    }

    public var kind: ItemKind {
        get { ItemKind(rawValue: kindRaw) ?? .text }
        set { kindRaw = newValue.rawValue }
    }
}
```

Create `Sources/StashCore/StashSchema.swift`:

```swift
import Foundation
import SwiftData

/// Schema versioning is on from v1, so the first schema change is an ordinary
/// migration rather than a rewrite.
public enum StashSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    public static var models: [any PersistentModel.Type] { [ClipboardItem.self] }
}

public enum StashMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [StashSchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}
```

- [ ] **Step 5: Implement `Store` record and dedupe**

Create `Sources/StashCore/Store.swift`:

```swift
import Foundation
import SwiftData

/// Persistence, ordering, dedupe. Everything here runs on the main actor because
/// `ModelContext` and `ClipboardItem` are not Sendable.
@MainActor
public final class Store {
    public static let itemCap = 500
    public static let imageBudgetBytes = 500 * 1024 * 1024

    public let imageStore: ImageStore
    private let container: ModelContainer
    private let context: ModelContext

    public init(container: ModelContainer, imageStore: ImageStore) {
        self.container = container
        self.imageStore = imageStore
        self.context = ModelContext(container)
    }

    public static func container(at storeURL: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration(url: storeURL)
        return try ModelContainer(
            for: ClipboardItem.self,
            migrationPlan: StashMigrationPlan.self,
            configurations: configuration
        )
    }

    public static func inMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: ClipboardItem.self,
            migrationPlan: StashMigrationPlan.self,
            configurations: configuration
        )
    }

    /// Newest-copied first.
    public func allItems() throws -> [ClipboardItem] {
        let descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.lastCopiedAt, order: .reverse)]
        )
        return try context.fetch(descriptor)
    }

    /// Insert, or promote an existing row with the same content hash to the top.
    /// Promotion preserves `createdAt` and `isPinned`, and never writes a second image file.
    @discardableResult
    public func record(
        _ content: CapturedContent,
        sourceBundleID: String?,
        at date: Date
    ) throws -> ClipboardItem {
        if let existing = try item(withHash: content.contentHash) {
            existing.lastCopiedAt = date
            if let sourceBundleID { existing.sourceBundleID = sourceBundleID }
            try context.save()
            return existing
        }

        var imageFilename: String?
        var imageByteCount = 0
        if case .image(let png) = content.payload {
            imageFilename = try imageStore.write(png: png)
            imageByteCount = png.count
        }

        var rtfData: Data?
        if case .richText(let rtf, _) = content.payload {
            rtfData = rtf
        }

        let item = ClipboardItem(
            contentHash: content.contentHash,
            kind: content.kind,
            text: content.previewText,
            rtfData: rtfData,
            imageFilename: imageFilename,
            imageByteCount: imageByteCount,
            sourceBundleID: sourceBundleID,
            createdAt: date,
            lastCopiedAt: date
        )
        context.insert(item)
        try context.save()
        return item
    }

    private func item(withHash hash: String) throws -> ClipboardItem? {
        var descriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.contentHash == hash }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Persist pending changes made directly on a fetched item (e.g. `isPinned`).
    public func save() throws {
        try context.save()
    }
}
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 16 tests pass, 0 failures.

If `promotionPreservesThePinnedFlag` fails because the pin was not persisted, the test mutates `item.isPinned` without saving; add `try store.save()` after the mutation in the test. Do not weaken the assertion.

- [ ] **Step 7: Commit**

```bash
git add Sources/StashCore Tests/StashCoreTests
git commit -m "Add SwiftData model, versioned schema and dedupe-on-record"
```

---

### Task 4: Item cap, pin exemption, search and category filter

**Files:**

- Modify: `Sources/StashCore/Store.swift`
- Test: `Tests/StashCoreTests/StoreCapTests.swift`
- Test: `Tests/StashCoreTests/StoreSearchTests.swift`

**Interfaces:**

- Consumes: `Store` (Task 3).
- Produces, added to `Store`:
  - `func enforceItemCap() throws`
  - `func items(matching query: String, kind: ItemKind?) throws -> [ClipboardItem]`
  - `func setPinned(_ pinned: Bool, on item: ClipboardItem) throws`
  - `func delete(_ item: ClipboardItem) throws`
  - `func deleteAll() throws`
  - `record` now calls `enforceItemCap()` before returning.

- [ ] **Step 1: Write the failing cap tests**

Create `Tests/StashCoreTests/StoreCapTests.swift`:

```swift
import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeCapStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    return (Store(container: try Store.inMemoryContainer(), imageStore: images), dir)
}

@MainActor
@Test func unpinnedItemsAreCappedAtFiveHundred() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    for index in 0..<510 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    let items = try store.allItems()
    #expect(items.count == 500)
    #expect(items.first?.text == "item-509")
    #expect(items.last?.text == "item-10")   // the 10 oldest were evicted
}

@MainActor
@Test func pinnedItemsAreExemptFromTheItemCap() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let oldest = try store.record(.text("keep-me"), sourceBundleID: nil,
                                  at: Date(timeIntervalSince1970: 0))
    try store.setPinned(true, on: oldest)

    for index in 1..<520 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    let items = try store.allItems()
    #expect(items.count == 501)                                  // 500 unpinned + 1 pinned
    #expect(items.contains { $0.text == "keep-me" })
}

@MainActor
@Test func evictingAnImageRowDeletesItsBackingFile() throws {
    let (store, dir) = try makeCapStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let image = try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil,
                                 at: Date(timeIntervalSince1970: 0))
    let filename = try #require(image.imageFilename)

    for index in 1...500 {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSince1970: Double(index)))
    }

    #expect(try store.imageStore.existingFilenames().contains(filename) == false)
}
```

- [ ] **Step 2: Write the failing search tests**

Create `Tests/StashCoreTests/StoreSearchTests.swift`:

```swift
import Foundation
import Testing
@testable import StashCore

@MainActor
private func makeSearchStore() throws -> (Store, URL) {
    let dir = try Fixtures.temporaryDirectory()
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    try store.record(.text("Hello World"), sourceBundleID: nil, at: Date(timeIntervalSince1970: 1))
    try store.record(.richText(rtf: Fixtures.sampleRTF, plain: "Hello rich world"),
                     sourceBundleID: nil, at: Date(timeIntervalSince1970: 2))
    try store.record(.image(png: Fixtures.onePixelPNG), sourceBundleID: nil,
                     at: Date(timeIntervalSince1970: 3))
    return (store, dir)
}

@MainActor
@Test func emptyQueryReturnsEverythingNewestFirst() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let items = try store.items(matching: "", kind: nil)
    #expect(items.count == 3)
    #expect(items[0].kind == .image)
}

@MainActor
@Test func searchIsCaseInsensitiveAndMatchesPlainTextOfRichText() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let items = try store.items(matching: "WORLD", kind: nil)
    #expect(items.count == 2)
    #expect(items.allSatisfy { $0.kind != .image })
}

@MainActor
@Test func kindFilterNarrowsToOneCategory() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    #expect(try store.items(matching: "", kind: .image).count == 1)
    #expect(try store.items(matching: "", kind: .richText).count == 1)
    #expect(try store.items(matching: "", kind: .text).count == 1)
}

@MainActor
@Test func searchAndKindFilterCombine() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    #expect(try store.items(matching: "world", kind: .text).count == 1)
    #expect(try store.items(matching: "nothing", kind: .text).isEmpty)
}

@MainActor
@Test func deleteRemovesTheRowAndItsImageFile() throws {
    let (store, dir) = try makeSearchStore()
    defer { try? FileManager.default.removeItem(at: dir) }

    let image = try #require(try store.items(matching: "", kind: .image).first)
    let filename = try #require(image.imageFilename)
    try store.delete(image)

    #expect(try store.items(matching: "", kind: .image).isEmpty)
    #expect(try store.imageStore.existingFilenames().contains(filename) == false)
}
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `swift test --filter unpinnedItemsAreCappedAtFiveHundred`
Expected: FAIL — compile error, `value of type 'Store' has no member 'setPinned'`.

- [ ] **Step 4: Add cap, pin, search and delete to `Store`**

In `Sources/StashCore/Store.swift`, insert these methods inside the `Store` class, after `record(_:sourceBundleID:at:)`:

```swift
    /// Filtering happens in memory. At a 500-item cap this is instantaneous and
    /// keeps the search semantics (case/diacritic-insensitive substring) out of the
    /// predicate language.
    public func items(matching query: String, kind: ItemKind?) throws -> [ClipboardItem] {
        var items = try allItems()
        if let kind {
            items = items.filter { $0.kind == kind }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        return items.filter {
            guard let text = $0.text else { return false }
            return text.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    public func setPinned(_ pinned: Bool, on item: ClipboardItem) throws {
        item.isPinned = pinned
        try context.save()
    }

    public func delete(_ item: ClipboardItem) throws {
        if let filename = item.imageFilename {
            try? imageStore.delete(filename: filename)
        }
        context.delete(item)
        try context.save()
    }

    public func deleteAll() throws {
        for item in try allItems() {
            if let filename = item.imageFilename {
                try? imageStore.delete(filename: filename)
            }
            context.delete(item)
        }
        try context.save()
    }

    /// Keep at most `itemCap` unpinned items, oldest by last-copied evicted first.
    /// Pinned items do not count toward the cap and are never evicted.
    public func enforceItemCap() throws {
        let unpinned = try allItems().filter { !$0.isPinned }
        guard unpinned.count > Self.itemCap else { return }
        for item in unpinned.dropFirst(Self.itemCap) {
            if let filename = item.imageFilename {
                try? imageStore.delete(filename: filename)
            }
            context.delete(item)
        }
        try context.save()
    }
```

- [ ] **Step 5: Call the cap from `record`**

In `record(_:sourceBundleID:at:)`, replace the final two lines:

```swift
        context.insert(item)
        try context.save()
        return item
```

with:

```swift
        context.insert(item)
        try context.save()
        try enforceItemCap()
        return item
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 24 tests pass, 0 failures.

- [ ] **Step 7: Commit**

```bash
git add Sources/StashCore/Store.swift Tests/StashCoreTests
git commit -m "Enforce 500-item cap with pin exemption, add search and category filter"
```

---

### Task 5: Image budget eviction

**Files:**

- Modify: `Sources/StashCore/Store.swift`
- Test: `Tests/StashCoreTests/StoreImageBudgetTests.swift`

**Interfaces:**

- Consumes: `Store` (Tasks 3–4).
- Produces, added to `Store`:
  - `var imageBudgetBytesOverride: Int?` — settable so tests can use a small budget instead of writing 500 MB
  - `var effectiveImageBudget: Int { imageBudgetBytesOverride ?? Self.imageBudgetBytes }`
  - `func totalImageBytes() throws -> Int`
  - `func enforceImageBudget() throws`
  - `record` now calls `enforceImageBudget()` after `enforceItemCap()`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/StashCoreTests/StoreImageBudgetTests.swift`:

```swift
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
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter imageBudgetEvictsOldestImagesFirst`
Expected: FAIL — compile error, `value of type 'Store' has no member 'imageBudgetBytesOverride'`.

- [ ] **Step 3: Implement the image budget**

In `Sources/StashCore/Store.swift`, add this stored property next to `imageStore`:

```swift
    /// Tests set a small budget so they do not have to write 500 MB of PNGs.
    public var imageBudgetBytesOverride: Int?
```

Then add these methods after `enforceItemCap()`:

```swift
    public var effectiveImageBudget: Int {
        imageBudgetBytesOverride ?? Self.imageBudgetBytes
    }

    public func totalImageBytes() throws -> Int {
        try allItems().reduce(0) { $0 + ($1.imageFilename == nil ? 0 : $1.imageByteCount) }
    }

    /// A second, independent budget. Evicts oldest image rows (and their files) until
    /// unpinned image bytes fit. Pinned images never count and are never evicted.
    public func enforceImageBudget() throws {
        let images = try allItems().filter { $0.imageFilename != nil }
        var unpinnedBytes = images.filter { !$0.isPinned }.reduce(0) { $0 + $1.imageByteCount }
        guard unpinnedBytes > effectiveImageBudget else { return }

        for item in images.reversed() where !item.isPinned {   // oldest first
            guard unpinnedBytes > effectiveImageBudget else { break }
            unpinnedBytes -= item.imageByteCount
            if let filename = item.imageFilename {
                try? imageStore.delete(filename: filename)
            }
            context.delete(item)
        }
        try context.save()
    }
```

- [ ] **Step 4: Call the image budget from `record`**

In `record(_:sourceBundleID:at:)`, replace:

```swift
        try enforceItemCap()
        return item
```

with:

```swift
        try enforceItemCap()
        try enforceImageBudget()
        return item
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 27 tests pass, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add Sources/StashCore/Store.swift Tests/StashCoreTests
git commit -m "Add 500 MB image budget eviction with pin exemption"
```

---

### Task 6: Pasteboard abstraction and content extraction

**Files:**

- Create: `Sources/StashCore/PasteboardReading.swift`
- Create: `Sources/StashCore/ContentExtractor.swift`
- Test: `Tests/StashCoreTests/FakePasteboard.swift`
- Test: `Tests/StashCoreTests/ContentExtractorTests.swift`

**Interfaces:**

- Consumes: `CapturedContent` (Task 3).
- Produces:
  - `@MainActor public protocol PasteboardReading: AnyObject` with `var changeCount: Int { get }`, `var availableTypes: [NSPasteboard.PasteboardType] { get }`, `func data(forType: NSPasteboard.PasteboardType) -> Data?`, `func string(forType: NSPasteboard.PasteboardType) -> String?`
  - `@MainActor public final class SystemPasteboard: PasteboardReading` with `init(pasteboard: NSPasteboard = .general)` and `public let pasteboard: NSPasteboard`
  - `public enum ExtractionResult: Equatable, Sendable { case captured(CapturedContent); case empty; case imageTooLarge(byteCount: Int) }`
  - `public enum ContentExtractor` with `static let maxImageBytes = 32 * 1024 * 1024` and `@MainActor static func extract(from pasteboard: PasteboardReading, maxImageBytes: Int = ContentExtractor.maxImageBytes) -> ExtractionResult`
- Produces (tests): `@MainActor final class FakePasteboard: PasteboardReading` with `var changeCount: Int`, `var contents: [NSPasteboard.PasteboardType: Data]`, and `func set(_ items: [NSPasteboard.PasteboardType: Data], bumpingChangeCount: Bool = true)`

- [ ] **Step 1: Write the fake pasteboard**

Create `Tests/StashCoreTests/FakePasteboard.swift`:

```swift
import AppKit
import Foundation
@testable import StashCore

@MainActor
final class FakePasteboard: PasteboardReading {
    var changeCount: Int = 0
    var contents: [NSPasteboard.PasteboardType: Data] = [:]

    var availableTypes: [NSPasteboard.PasteboardType] { Array(contents.keys) }

    func data(forType type: NSPasteboard.PasteboardType) -> Data? {
        contents[type]
    }

    func string(forType type: NSPasteboard.PasteboardType) -> String? {
        contents[type].flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Replace the whole pasteboard, the way a real copy does.
    func set(_ items: [NSPasteboard.PasteboardType: Data], bumpingChangeCount: Bool = true) {
        contents = items
        if bumpingChangeCount { changeCount += 1 }
    }

    func setText(_ text: String) {
        set([.string: Data(text.utf8)])
    }
}
```

- [ ] **Step 2: Write the failing extraction tests**

Create `Tests/StashCoreTests/ContentExtractorTests.swift`:

```swift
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
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `swift test --filter extractsPlainText`
Expected: FAIL — compile error, `cannot find 'ContentExtractor' in scope`.

- [ ] **Step 4: Implement `PasteboardReading`**

Create `Sources/StashCore/PasteboardReading.swift`:

```swift
import AppKit
import Foundation

/// The seam that makes capture testable. `NSPasteboard` cannot be constructed with
/// arbitrary contents in a unit test, so everything reads through this protocol.
@MainActor
public protocol PasteboardReading: AnyObject {
    var changeCount: Int { get }
    /// `NSPasteboard.types` is optional; this is the non-optional form.
    var availableTypes: [NSPasteboard.PasteboardType] { get }
    func data(forType type: NSPasteboard.PasteboardType) -> Data?
    func string(forType type: NSPasteboard.PasteboardType) -> String?
}

@MainActor
public final class SystemPasteboard: PasteboardReading {
    public let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int { pasteboard.changeCount }

    public var availableTypes: [NSPasteboard.PasteboardType] { pasteboard.types ?? [] }

    public func data(forType type: NSPasteboard.PasteboardType) -> Data? {
        pasteboard.data(forType: type)
    }

    public func string(forType type: NSPasteboard.PasteboardType) -> String? {
        pasteboard.string(forType: type)
    }
}
```

- [ ] **Step 5: Implement `ContentExtractor`**

Create `Sources/StashCore/ContentExtractor.swift`:

```swift
import AppKit
import Foundation
import os

public enum ExtractionResult: Equatable, Sendable {
    case captured(CapturedContent)
    case empty
    case imageTooLarge(byteCount: Int)
}

/// Reads the richest usable representation off a pasteboard.
/// Preference order is plain text -> rich text (RTF/HTML) -> image.
public enum ContentExtractor {
    public static let maxImageBytes = 32 * 1024 * 1024

    private static let log = Logger(subsystem: "com.debsnil.stash", category: "extraction")

    @MainActor
    public static func extract(
        from pasteboard: PasteboardReading,
        maxImageBytes: Int = ContentExtractor.maxImageBytes
    ) -> ExtractionResult {
        if let png = pngData(from: pasteboard) {
            guard png.count <= maxImageBytes else {
                log.notice("Skipping image of \(png.count) bytes: exceeds per-item limit of \(maxImageBytes)")
                return .imageTooLarge(byteCount: png.count)
            }
            return .captured(.image(png: png))
        }

        if let rtf = pasteboard.data(forType: .rtf),
           let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil),
           !attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .captured(.richText(rtf: rtf, plain: attributed.string))
        }

        // Browsers often offer HTML but no RTF. Convert once, so `.richText` stays a
        // single shape and pasting into Notes or Word still keeps formatting.
        if let html = pasteboard.data(forType: .html),
           let attributed = try? NSAttributedString(
               data: html,
               options: [.documentType: NSAttributedString.DocumentType.html,
                         .characterEncoding: String.Encoding.utf8.rawValue],
               documentAttributes: nil
           ),
           !attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let rtf = attributed.rtf(
               from: NSRange(location: 0, length: attributed.length),
               documentAttributes: [:]
           ) {
            return .captured(.richText(rtf: rtf, plain: attributed.string))
        }

        if let text = pasteboard.string(forType: .string),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .captured(.text(text))
        }

        return .empty
    }

    /// PNG is taken as-is. TIFF (what screenshots and most apps put on the pasteboard)
    /// is re-encoded once, so the store only ever holds PNGs.
    @MainActor
    private static func pngData(from pasteboard: PasteboardReading) -> Data? {
        if let png = pasteboard.data(forType: .png) {
            return png
        }
        guard let tiff = pasteboard.data(forType: .tiff),
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }
}
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 36 tests pass, 0 failures.

- [ ] **Step 7: Commit**

```bash
git add Sources/StashCore Tests/StashCoreTests
git commit -m "Add pasteboard protocol seam and content extraction with type preference"
```

---

### Task 7: Privacy filtering

**Files:**

- Create: `Sources/StashCore/PrivacyFilter.swift`
- Test: `Tests/StashCoreTests/PrivacyFilterTests.swift`

**Interfaces:**

- Consumes: nothing beyond AppKit types.
- Produces:
  - `public struct PrivacyFilter: Equatable, Sendable` with `var excludedBundleIDs: Set<String>`, `init(excludedBundleIDs: Set<String> = [])`, `func decide(availableTypes: [NSPasteboard.PasteboardType], sourceBundleID: String?) -> Decision`
  - `public enum Decision: Equatable, Sendable { case allow; case concealed; case transient; case excludedApp(String) }` with `var isAllowed: Bool`
  - `public static let concealedType: NSPasteboard.PasteboardType` = `"org.nspasteboard.ConcealedType"`
  - `public static let transientType: NSPasteboard.PasteboardType` = `"org.nspasteboard.TransientType"`

- [ ] **Step 1: Write the failing tests**

Create `Tests/StashCoreTests/PrivacyFilterTests.swift`:

```swift
import AppKit
import Foundation
import Testing
@testable import StashCore

@Test func plainTextFromAnUnlistedAppIsAllowed() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: "com.apple.Safari") == .allow)
}

@Test func concealedMarkerIsSkipped() {
    let filter = PrivacyFilter()
    let decision = filter.decide(
        availableTypes: [.string, PrivacyFilter.concealedType],
        sourceBundleID: "com.apple.Safari"
    )
    #expect(decision == .concealed)
}

@Test func transientMarkerIsSkipped() {
    let filter = PrivacyFilter()
    let decision = filter.decide(
        availableTypes: [.string, PrivacyFilter.transientType],
        sourceBundleID: nil
    )
    #expect(decision == .transient)
}

@Test func excludedBundleIDIsSkipped() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    let decision = filter.decide(availableTypes: [.string], sourceBundleID: "com.1password.1password")
    #expect(decision == .excludedApp("com.1password.1password"))
}

@Test func exclusionMatchesBundleIDCaseInsensitivelyButNotDisplayName() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: "COM.1Password.1Password")
            == .excludedApp("COM.1Password.1Password"))
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: "1Password") == .allow)
}

@Test func unknownSourceAppIsAllowedBecauseAttributionIsBestEffort() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: nil) == .allow)
}

@Test func markersWinOverAppAllowance() {
    let filter = PrivacyFilter()
    let decision = filter.decide(
        availableTypes: [PrivacyFilter.concealedType, PrivacyFilter.transientType],
        sourceBundleID: "com.apple.Safari"
    )
    #expect(decision == .concealed)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter concealedMarkerIsSkipped`
Expected: FAIL — compile error, `cannot find 'PrivacyFilter' in scope`.

- [ ] **Step 3: Implement `PrivacyFilter`**

Create `Sources/StashCore/PrivacyFilter.swift`:

```swift
import AppKit
import Foundation

/// Two independent filters, both applied before anything is persisted.
/// Neither filter touches the system clipboard — excluded content still copies and
/// pastes normally, it is simply not recorded.
public struct PrivacyFilter: Equatable, Sendable {
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    public enum Decision: Equatable, Sendable {
        case allow
        case concealed
        case transient
        case excludedApp(String)

        public var isAllowed: Bool { self == .allow }
    }

    /// Bundle identifiers, never display names. Compared case-insensitively because
    /// bundle IDs are case-insensitive in practice.
    public var excludedBundleIDs: Set<String>

    public init(excludedBundleIDs: Set<String> = []) {
        self.excludedBundleIDs = excludedBundleIDs
    }

    public func decide(
        availableTypes: [NSPasteboard.PasteboardType],
        sourceBundleID: String?
    ) -> Decision {
        if availableTypes.contains(Self.concealedType) { return .concealed }
        if availableTypes.contains(Self.transientType) { return .transient }

        // Attribution is a heuristic (NSPasteboard does not report the writer), so an
        // unknown source is allowed rather than blocked.
        if let sourceBundleID,
           excludedBundleIDs.contains(where: { $0.compare(sourceBundleID, options: .caseInsensitive) == .orderedSame }) {
            return .excludedApp(sourceBundleID)
        }

        return .allow
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 43 tests pass, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Sources/StashCore/PrivacyFilter.swift Tests/StashCoreTests/PrivacyFilterTests.swift
git commit -m "Add privacy filter for concealed markers and excluded bundle IDs"
```

---

### Task 8: Clipboard monitor

**Files:**

- Create: `Sources/StashCore/ClipboardMonitor.swift`
- Test: `Tests/StashCoreTests/ClipboardMonitorTests.swift`

**Interfaces:**

- Consumes: `PasteboardReading`, `ContentExtractor`, `PrivacyFilter`, `Store`.
- Produces: `@MainActor public final class ClipboardMonitor`
  - `public static let pollInterval: TimeInterval = 0.2`
  - `init(pasteboard: PasteboardReading, store: Store, frontmostBundleID: @escaping @MainActor () -> String?, maxImageBytes: Int = ContentExtractor.maxImageBytes)`
  - `public var filter: PrivacyFilter`
  - `public var onError: (@MainActor (any Error) -> Void)?`
  - `public func markSelfCausedChange(_ changeCount: Int)`
  - `@discardableResult public func tick(now: Date) -> TickOutcome` — the manually drivable unit of work
  - `public func start()` / `public func stop()`
  - `public enum TickOutcome: Equatable, Sendable { case noChange; case selfCaused; case filtered(PrivacyFilter.Decision); case skippedEmpty; case skippedOversizedImage(byteCount: Int); case recorded(hash: String) }`

- [ ] **Step 1: Write the failing tests**

Create `Tests/StashCoreTests/ClipboardMonitorTests.swift`:

```swift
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
@Test func firstTickRecordsWhateverIsAlreadyOnThePasteboard() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.setText("hello")
    let outcome = harness.monitor.tick(now: Date(timeIntervalSince1970: 1))

    #expect(outcome == .recorded(hash: ContentHasher.hash("hello")))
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
            == .recorded(hash: ContentHasher.hash("typed by hand")))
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
@Test func emptyPasteboardChangeIsSkipped() throws {
    let harness = try Harness()
    defer { harness.cleanUp() }

    harness.pasteboard.set([:])
    #expect(harness.monitor.tick(now: Date(timeIntervalSince1970: 1)) == .skippedEmpty)
    #expect(try harness.store.allItems().isEmpty)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter selfCausedChangeIsSkippedExactlyOnce`
Expected: FAIL — compile error, `cannot find 'ClipboardMonitor' in scope`.

- [ ] **Step 3: Implement `ClipboardMonitor`**

Create `Sources/StashCore/ClipboardMonitor.swift`:

```swift
import AppKit
import Foundation
import os

/// macOS provides no clipboard-change notification, so this polls `changeCount`
/// every 0.2 s. `tick(now:)` is the whole unit of work and is driven manually in tests;
/// `start()` only attaches a timer to it.
@MainActor
public final class ClipboardMonitor {
    public static let pollInterval: TimeInterval = 0.2

    public enum TickOutcome: Equatable, Sendable {
        case noChange
        case selfCaused
        case filtered(PrivacyFilter.Decision)
        case skippedEmpty
        case skippedOversizedImage(byteCount: Int)
        case recorded(hash: String)
    }

    public var filter = PrivacyFilter()
    public var onError: (@MainActor (any Error) -> Void)?

    private let pasteboard: any PasteboardReading
    private let store: Store
    private let frontmostBundleID: @MainActor () -> String?
    private let maxImageBytes: Int
    private let log = Logger(subsystem: "com.debsnil.stash", category: "monitor")

    /// `nil` means "nothing seen yet", so the first tick captures whatever is already
    /// on the pasteboard at launch.
    private var lastSeenChangeCount: Int?
    private var selfCausedChangeCount: Int?
    private var timer: Timer?

    public init(
        pasteboard: any PasteboardReading,
        store: Store,
        frontmostBundleID: @escaping @MainActor () -> String?,
        maxImageBytes: Int = ContentExtractor.maxImageBytes
    ) {
        self.pasteboard = pasteboard
        self.store = store
        self.frontmostBundleID = frontmostBundleID
        self.maxImageBytes = maxImageBytes
    }

    /// Called right after the app writes to the pasteboard, so the resulting change
    /// is not re-recorded as a new copy.
    public func markSelfCausedChange(_ changeCount: Int) {
        selfCausedChangeCount = changeCount
    }

    public func start() {
        guard timer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { _ in
            MainActor.assumeIsolated { self.tick(now: Date()) }
        }
        timer.tolerance = Self.pollInterval / 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    @discardableResult
    public func tick(now: Date) -> TickOutcome {
        let current = pasteboard.changeCount
        guard current != lastSeenChangeCount else { return .noChange }
        lastSeenChangeCount = current

        if current == selfCausedChangeCount {
            selfCausedChangeCount = nil
            return .selfCaused
        }

        let sourceBundleID = frontmostBundleID()
        let decision = filter.decide(
            availableTypes: pasteboard.availableTypes,
            sourceBundleID: sourceBundleID
        )
        guard decision.isAllowed else {
            log.debug("Skipping clipboard change: \(String(describing: decision))")
            return .filtered(decision)
        }

        switch ContentExtractor.extract(from: pasteboard, maxImageBytes: maxImageBytes) {
        case .empty:
            return .skippedEmpty
        case .imageTooLarge(let byteCount):
            return .skippedOversizedImage(byteCount: byteCount)
        case .captured(let content):
            do {
                try store.record(content, sourceBundleID: sourceBundleID, at: now)
                return .recorded(hash: content.contentHash)
            } catch {
                log.error("Failed to record clipboard item: \(error.localizedDescription)")
                onError?(error)
                return .skippedEmpty
            }
        }
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 51 tests pass, 0 failures.

- [ ] **Step 5: Commit**

```bash
git add Sources/StashCore/ClipboardMonitor.swift Tests/StashCoreTests/ClipboardMonitorTests.swift
git commit -m "Add polling clipboard monitor with self-caused change suppression"
```

---

### Task 9: App bundle, menu bar shell, settings persistence

**Files:**

- Create: `Resources/Info.plist`
- Create: `scripts/make-app.sh`
- Create: `Sources/StashCore/AppSettings.swift`
- Modify: `Sources/Stash/StashApp.swift`
- Create: `Sources/Stash/AppModel.swift`
- Test: `Tests/StashCoreTests/SettingsStoreTests.swift`

**Interfaces:**

- Consumes: `StashPaths`, `Store`, `ImageStore`, `ClipboardMonitor`, `PrivacyFilter`.
- Produces:
  - `public struct AppSettings: Codable, Equatable, Sendable` with `var hotkeyKeyCode: UInt32 = 9`, `var hotkeyModifiers: UInt32 = 768`, `var excludedBundleIDs: [String] = []`, `var hasShownAccessibilityExplainer: Bool = false`; `static let `default`: AppSettings`
  - `@MainActor public final class SettingsStore` with `init(url: URL)`, `var settings: AppSettings { get set }` (setter persists), `func reload()`
  - `@MainActor @Observable final class AppModel` with `let store: Store`, `let monitor: ClipboardMonitor`, `let settingsStore: SettingsStore`, `var searchText: String`, `var kindFilter: ItemKind?`, `var items: [ClipboardItem]`, `var statusMessage: String?`, `func refresh()`, `static func live() throws -> AppModel`

- [ ] **Step 1: Write the failing settings tests**

Create `Tests/StashCoreTests/SettingsStoreTests.swift`:

```swift
import Foundation
import Testing
@testable import StashCore

@MainActor
@Test func defaultsAreCommandShiftV() {
    #expect(AppSettings.default.hotkeyKeyCode == 9)      // kVK_ANSI_V
    #expect(AppSettings.default.hotkeyModifiers == 768)  // cmdKey | shiftKey
    #expect(AppSettings.default.excludedBundleIDs.isEmpty)
    #expect(AppSettings.default.hasShownAccessibilityExplainer == false)
}

@MainActor
@Test func missingFileYieldsDefaults() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = SettingsStore(url: dir.appending(path: "settings.json"))
    #expect(store.currentSettings == AppSettings.default)
}

@MainActor
@Test func settingsRoundTripThroughDisk() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "settings.json")

    let writer = SettingsStore(url: url)
    var updated = AppSettings.default
    updated.hotkeyModifiers = 2304                  // cmdKey | optionKey
    updated.excludedBundleIDs = ["com.1password.1password"]
    writer.settings = updated

    let reader = SettingsStore(url: url)
    #expect(reader.settings == updated)
}

@MainActor
@Test func corruptSettingsFileFallsBackToDefaults() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "settings.json")
    try Data("this is not json".utf8).write(to: url)

    #expect(SettingsStore(url: url).settings == AppSettings.default)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter settingsRoundTripThroughDisk`
Expected: FAIL — compile error, `cannot find 'SettingsStore' in scope`.

- [ ] **Step 3: Implement settings**

Create `Sources/StashCore/AppSettings.swift`:

```swift
import Foundation
import os

public struct AppSettings: Codable, Equatable, Sendable {
    /// Carbon virtual key code. 9 == kVK_ANSI_V.
    public var hotkeyKeyCode: UInt32 = 9
    /// Carbon modifier mask. 768 == cmdKey (256) | shiftKey (512).
    public var hotkeyModifiers: UInt32 = 768
    /// Bundle identifiers never to record from. Best-effort — see the design spec.
    public var excludedBundleIDs: [String] = []
    public var hasShownAccessibilityExplainer: Bool = false

    public init() {}

    public static let `default` = AppSettings()
}

/// JSON on disk next to the database. Small enough that every write is a full rewrite.
@MainActor
public final class SettingsStore {
    private let url: URL
    private let log = Logger(subsystem: "com.debsnil.stash", category: "settings")

    /// The current settings in memory. Written to disk every time the `settings`
    /// property setter is called. Use `reload()` to re-read from disk without
    /// writing.
    public private(set) var currentSettings: AppSettings

    public init(url: URL) {
        self.url = url
        self.currentSettings = Self.read(from: url, log: Logger(subsystem: "com.debsnil.stash", category: "settings"))
    }

    /// Read-write access to settings. Getting returns the in-memory value;
    /// setting persists to disk immediately.
    public var settings: AppSettings {
        get { currentSettings }
        set {
            currentSettings = newValue
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try encoder.encode(newValue).write(to: url, options: .atomic)
            } catch {
                log.error("Could not save settings: \(error.localizedDescription)")
            }
        }
    }

    /// Re-read settings from disk, discarding any in-memory changes.
    public func reload() {
        currentSettings = Self.read(from: url, log: log)
    }

    private static func read(from url: URL, log: Logger) -> AppSettings {
        guard let data = try? Data(contentsOf: url) else { return .default }
        do {
            return try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            log.error("Settings file unreadable, using defaults: \(error.localizedDescription)")
            return .default
        }
    }
}
```

- [ ] **Step 4: Run the settings tests to verify they pass**

Run: `swift test --filter settingsRoundTripThroughDisk`
Expected: PASS.

- [ ] **Step 5: Write the app bundle plist**

Create `Resources/Info.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Stash</string>
    <key>CFBundleDisplayName</key>
    <string>Stash</string>
    <key>CFBundleExecutable</key>
    <string>Stash</string>
    <key>CFBundleIdentifier</key>
    <string>com.debsnil.stash</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key>
    <string>Personal use.</string>
</dict>
</plist>
```

`LSUIElement` is what gives a menu bar icon with no Dock icon.

- [ ] **Step 6: Write the bundle assembly script**

Create `scripts/make-app.sh`:

```bash
#!/bin/bash
# Assembles Stash.app from the swift build output. SPM produces a bare executable;
# a global hotkey, a menu-bar-only app and Accessibility permission all need a bundle.
set -euo pipefail

CONFIG="${1:-debug}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c "$CONFIG" --product Stash
BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)"
APP="$BIN_PATH/Stash.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$BIN_PATH/Stash" "$APP/Contents/MacOS/Stash"

# Ad-hoc signature. macOS keys the Accessibility grant off the signature plus the
# bundle id, so a stable ad-hoc identity keeps the grant across rebuilds.
codesign --force --sign - "$APP"

echo "$APP"
```

Make it executable:

```bash
chmod +x scripts/make-app.sh
```

- [ ] **Step 7: Implement `AppModel` and the real app shell**

Create `Sources/Stash/AppModel.swift`:

```swift
import AppKit
import Foundation
import Observation
import StashCore

/// The one object the SwiftUI views read from. Owns the live Store, the monitor and
/// settings, and republishes the filtered item list whenever anything changes.
@MainActor
@Observable
final class AppModel {
    let store: Store
    let monitor: ClipboardMonitor
    let settingsStore: SettingsStore

    // No `didSet` here: the @Observable macro rewrites stored properties into
    // computed accessors and property observers do not survive that transform.
    // The views call `refresh()` from `.onChange` instead (Task 12).
    var searchText = ""
    var kindFilter: ItemKind?
    private(set) var items: [ClipboardItem] = []
    var statusMessage: String?

    init(store: Store, monitor: ClipboardMonitor, settingsStore: SettingsStore) {
        self.store = store
        self.monitor = monitor
        self.settingsStore = settingsStore
        monitor.filter = PrivacyFilter(excludedBundleIDs: Set(settingsStore.settings.excludedBundleIDs))
        refresh()
    }

    static func live() throws -> AppModel {
        let support = StashPaths.supportDirectory(base: try StashPaths.defaultBaseDirectory())
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)

        let imageStore = try ImageStore(directory: StashPaths.imagesDirectory(in: support))
        let container = try Store.container(at: StashPaths.storeURL(in: support))
        let store = Store(container: container, imageStore: imageStore)
        let settingsStore = SettingsStore(url: StashPaths.settingsURL(in: support))

        let monitor = ClipboardMonitor(
            pasteboard: SystemPasteboard(),
            store: store,
            frontmostBundleID: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        )

        let model = AppModel(store: store, monitor: monitor, settingsStore: settingsStore)
        monitor.onError = { [weak model] error in
            model?.statusMessage = "Could not save clipboard item: \(error.localizedDescription)"
        }
        return model
    }

    func startMonitoring() {
        monitor.start()
    }

    func refresh() {
        do {
            items = try store.items(matching: searchText, kind: kindFilter)
        } catch {
            items = []
            statusMessage = "Could not read history: \(error.localizedDescription)"
        }
    }

    func togglePin(_ item: ClipboardItem) {
        do {
            try store.setPinned(!item.isPinned, on: item)
            refresh()
        } catch {
            statusMessage = "Could not update pin: \(error.localizedDescription)"
        }
    }

    func delete(_ item: ClipboardItem) {
        do {
            try store.delete(item)
            refresh()
        } catch {
            statusMessage = "Could not delete item: \(error.localizedDescription)"
        }
    }

    func applyExcludedBundleIDs(_ ids: [String]) {
        var settings = settingsStore.settings
        settings.excludedBundleIDs = ids
        settingsStore.settings = settings
        monitor.filter = PrivacyFilter(excludedBundleIDs: Set(ids))
    }
}
```

Replace `Sources/Stash/StashApp.swift` entirely:

```swift
import AppKit
import SwiftUI
import StashCore

@main
struct StashApp: App {
    @State private var model: AppModel?
    @State private var launchError: String?

    var body: some Scene {
        MenuBarExtra("Stash", systemImage: "doc.on.clipboard") {
            if let model {
                Text("\(model.items.count) items")
                Divider()
                SettingsLink { Text("Settings…") }
            } else if let launchError {
                Text(launchError)
            }
            Divider()
            Button("Quit Stash") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            if let model {
                SettingsView(model: model)
            } else {
                Text(launchError ?? "Starting…").padding()
            }
        }
    }

    init() {
        do {
            let model = try AppModel.live()
            model.startMonitoring()
            _model = State(initialValue: model)
        } catch {
            _launchError = State(initialValue: "Stash could not start: \(error.localizedDescription)")
        }
    }
}
```

`SettingsView` does not exist yet — Task 13 creates it. Until then, add a temporary stub at the bottom of `StashApp.swift` so the target compiles:

```swift
// Replaced by Views/SettingsView.swift in Task 13.
struct SettingsView: View {
    let model: AppModel
    var body: some View {
        Text("Settings").padding(40)
    }
}
```

- [ ] **Step 8: Build the app bundle and verify it runs**

Run: `swift build && ./scripts/make-app.sh`
Expected: prints a path ending in `Stash.app`.

Then: `open "$(./scripts/make-app.sh)"`

**Manual verification (no automated test is possible for a menu bar app):**

1. A clipboard icon appears in the menu bar. **No Dock icon appears.**
2. Copy some text in any app, wait one second, click the menu bar icon → the item count is at least 1.
3. Copy the same text again → the count does not increase (dedupe promoting, not duplicating).
4. `ls ~/Library/Application\ Support/Stash/` shows `Stash.store` and `images/`.
5. Quit from the menu.

- [ ] **Step 9: Run the full test suite**

Run: `swift test`
Expected: PASS — 55 tests pass, 0 failures.

- [ ] **Step 10: Commit**

```bash
git add Package.swift Resources scripts Sources Tests
git commit -m "Add app bundle, menu bar shell and persisted settings"
```

---

### Task 10: Global hotkey and the non-activating panel

**Files:**

- Create: `Sources/Stash/HotkeyManager.swift`
- Create: `Sources/Stash/PanelController.swift`
- Modify: `Sources/Stash/StashApp.swift`

**No automated tests.** Per spec §7, global hotkey capture and focus behaviour cannot be meaningfully automated. This task is verified by the manual script in Step 5.

> **Note:** `PanelController` uses Carbon key code constants (`kVK_DownArrow`, `kVK_UpArrow`, `kVK_Return`, `kVK_Escape`) in its `installKeyMonitor` method. Add `import Carbon.HIToolbox` to `PanelController.swift`.

**Interfaces:**

- Consumes: `AppModel` (Task 9).
- Produces:
  - `struct HotkeyShortcut: Equatable, Sendable` with `var keyCode: UInt32`, `var modifiers: UInt32`, `static let commandShiftV`, `static let optionCommandV`, `var displayString: String`
  - `@MainActor final class HotkeyManager` with `enum RegistrationError: Error, LocalizedError { case registrationFailed(OSStatus) }`, `func register(_ shortcut: HotkeyShortcut, handler: @escaping @MainActor () -> Void) throws`, `func unregister()`, `private(set) var current: HotkeyShortcut?`
  - `@MainActor final class PanelController` with `init()`, `func setContent(_ view: some View)`, `func toggle()`, `func show()`, `func hide(restoringFocus: Bool)`, `private(set) var previousApplication: NSRunningApplication?`, `var isVisible: Bool`

- [ ] **Step 1: Implement `HotkeyManager`**

Create `Sources/Stash/HotkeyManager.swift`:

```swift
import AppKit
import Carbon.HIToolbox
import Foundation

/// Carbon `RegisterEventHotKey` is still the only reliable global hotkey API on macOS
/// and needs no special permission. ⌘V is never registered here — the app only ever
/// *synthesises* ⌘V, it does not intercept it.
struct HotkeyShortcut: Equatable, Sendable, Codable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let commandShiftV = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_V),
                                              modifiers: UInt32(cmdKey | shiftKey))
    /// Recommended alternative: collides with nothing standard.
    static let optionCommandV = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_V),
                                               modifiers: UInt32(cmdKey | optionKey))

    var displayString: String {
        var parts = ""
        if modifiers & UInt32(controlKey) != 0 { parts += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { parts += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { parts += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { parts += "⌘" }
        return parts + Self.keyName(for: keyCode)
    }

    /// Combinations macOS owns. `RegisterEventHotKey` succeeds on these without ever
    /// delivering the event, so they must be rejected by name rather than by status code.
    static func systemOwner(of shortcut: HotkeyShortcut) -> String? {
        let command = UInt32(cmdKey)
        let shift = UInt32(shiftKey)
        let known: [(UInt32, UInt32, String)] = [
            (UInt32(kVK_Space), command, "Spotlight"),
            (UInt32(kVK_Space), command | shift, "the input source switcher"),
            (UInt32(kVK_Tab), command, "the application switcher"),
            (UInt32(kVK_ANSI_3), command | shift, "screenshots"),
            (UInt32(kVK_ANSI_4), command | shift, "screenshots"),
            (UInt32(kVK_ANSI_5), command | shift, "screenshots"),
            (UInt32(kVK_ANSI_Q), command, "Quit"),
        ]
        return known.first { $0.0 == shortcut.keyCode && $0.1 == shortcut.modifiers }?.2
    }

    static func keyName(for keyCode: UInt32) -> String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "?"
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { buffer -> OSStatus in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return -1
            }
            return UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState, characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return "?" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

@MainActor
final class HotkeyManager {
    enum RegistrationError: Error, LocalizedError {
        case registrationFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .registrationFailed(let status):
                "The shortcut is already taken by another application or the system (error \(status))."
            }
        }
    }

    private(set) var current: HotkeyShortcut?

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var handler: (@MainActor () -> Void)?

    /// Carbon needs a C function pointer, which cannot capture. This holds the one
    /// live manager so the callback can find it. Guarded with a nil check inside the
    /// callback to handle the narrow race between unregister() clearing the reference
    /// and a pending event firing on the run loop.
    private static var active: HotkeyManager?

    func register(_ shortcut: HotkeyShortcut, handler: @escaping @MainActor () -> Void) throws {
        unregister()
        self.handler = handler
        Self.active = self

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, _ in
                    MainActor.assumeIsolated {
                        // Guard against the race where unregister() sets active = nil
                        // but a pending event fires before the handler is removed.
                        HotkeyManager.active?.handler?()
                    }
                    return noErr
                },
            1, &eventType, nil, &eventHandler
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x53545348), id: 1)   // 'STSH'
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr else {
            unregister()
            throw RegistrationError.registrationFailed(status)
        }
        current = shortcut
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        current = nil
    }
}
```

- [ ] **Step 2: Implement `PanelController`**

Create `Sources/Stash/PanelController.swift`:

```swift
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// SwiftUI cannot create a window that takes key focus without activating the app.
/// `.nonactivatingPanel` can: the panel becomes key (so typing and arrow keys reach it)
/// while the previously frontmost application stays put and can be re-activated on hide.
/// This is the only place AppKit window complexity lives.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private(set) var previousApplication: NSRunningApplication?
    private let panel: NSPanel

    var isVisible: Bool { panel.isVisible }

    override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.title = "Stash"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
    }

    func setContent(_ view: some View) {
        panel.contentView = NSHostingView(rootView: view)
    }

    func toggle() {
        if panel.isVisible {
            hide(restoringFocus: true)
        } else {
            show()
        }
    }

    func show() {
        // Record who had focus BEFORE the panel appears — this is what paste restores to.
        previousApplication = NSWorkspace.shared.frontmostApplication
        centerOnActiveScreen()
        panel.makeKeyAndOrderFront(nil)
    }

    func hide(restoringFocus: Bool) {
        panel.orderOut(nil)
        if restoringFocus {
            previousApplication?.activate()
        }
    }

    /// Losing key status (clicking elsewhere, Escape via the view) closes the panel.
    func windowDidResignKey(_ notification: Notification) {
        guard panel.isVisible else { return }
        hide(restoringFocus: false)
    }

    /// A local event monitor that intercepts keyDown events before the TextField consumes
    /// them. This is the primary keyboard-navigation path (see Task 12); `.onKeyPress` on
    /// a SwiftUI View does not fire when a focused TextField is eating arrow/return/escape.
    private var keyMonitor: Any?

    func installKeyMonitor(onDown: @escaping @MainActor () -> Void,
                           onUp: @escaping @MainActor () -> Void,
                           onReturn: @escaping @MainActor () -> Void,
                           onEscape: @escaping @MainActor () -> Void) {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                switch Int(event.keyCode) {
                case kVK_DownArrow: onDown(); return nil
                case kVK_UpArrow: onUp(); return nil
                case kVK_Return: onReturn(); return nil
                case kVK_Escape: onEscape(); return nil
                default: return event
                }
            }
        }
    }

    func uninstallKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func centerOnActiveScreen() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + visible.height * 0.1
        ))
    }
}
```

- [ ] **Step 3: Wire hotkey + panel into `AppModel`**

Add these stored properties and methods to `Sources/Stash/AppModel.swift`, inside `AppModel`:

```swift
    let panel = PanelController()
    let hotkeyManager = HotkeyManager()
    /// Non-nil when hotkey registration failed; shown in Settings, never swallowed.
    var hotkeyError: String?

    var currentShortcut: HotkeyShortcut {
        HotkeyShortcut(
            keyCode: settingsStore.settings.hotkeyKeyCode,
            modifiers: settingsStore.settings.hotkeyModifiers
        )
    }

    func registerHotkey() {
        // `RegisterEventHotKey` returns noErr even when the system or another app already
        // owns the combination — it only reports a conflict with *this* process. So the
        // well-known system shortcuts are checked by name first, and the OSStatus branch
        // still catches genuine registration failures.
        if let owner = HotkeyShortcut.systemOwner(of: currentShortcut) {
            hotkeyManager.unregister()
            hotkeyError = "\(currentShortcut.displayString) is reserved by macOS for \(owner). Pick a different shortcut."
            return
        }

        do {
            try hotkeyManager.register(currentShortcut) { [weak self] in
                self?.togglePanel()
            }
            hotkeyError = nil
        } catch {
            hotkeyError = "\(currentShortcut.displayString) could not be registered. \(error.localizedDescription)"
        }
    }

    func updateShortcut(_ shortcut: HotkeyShortcut) {
        var settings = settingsStore.settings
        settings.hotkeyKeyCode = shortcut.keyCode
        settings.hotkeyModifiers = shortcut.modifiers
        settingsStore.settings = settings
        registerHotkey()
    }

    func togglePanel() {
        if panel.isVisible {
            panel.hide(restoringFocus: true)
        } else {
            searchText = ""
            kindFilter = nil
            refresh()
            panel.show()
        }
    }
```

- [ ] **Step 4: Register the hotkey and install placeholder panel content at launch**

In `Sources/Stash/StashApp.swift`, replace the `init()` body's success branch:

```swift
        do {
            let model = try AppModel.live()
            model.startMonitoring()
            _model = State(initialValue: model)
        } catch {
```

with:

```swift
        do {
            let model = try AppModel.live()
            model.startMonitoring()
            model.panel.setContent(
                Text("Panel content arrives in Task 12")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
            model.registerHotkey()
            _model = State(initialValue: model)
        } catch {
```

- [ ] **Step 5: Manual verification (no automated test exists for this)**

Run: `open "$(./scripts/make-app.sh)"`

1. Focus TextEdit (or any text app) and type a word so you can see where focus is.
2. Press **⌘⇧V**. Expected: a floating panel appears in the middle of the screen reading "Panel content arrives in Task 12". The TextEdit window title bar dims but TextEdit remains the app behind the panel.
3. Press **⌘⇧V** again. Expected: the panel disappears and TextEdit's caret is blinking again — focus was restored.
4. Press **⌘⇧V**, then click on the TextEdit window. Expected: the panel closes on losing key status.
5. Confirm ⌘V still pastes normally in TextEdit. **If ⌘V has stopped working, stop — that is a bug against the "⌘V is never intercepted" constraint.**
6. Quit Stash from the menu bar. Press ⌘⇧V. Expected: nothing happens; the shortcut is released.

- [ ] **Step 6: Run the test suite (must still be green)**

Run: `swift test`
Expected: PASS — 55 tests pass, 0 failures.

- [ ] **Step 7: Commit**

```bash
git add Sources/Stash
git commit -m "Add Carbon global hotkey and non-activating panel with focus capture"
```

---

### Task 11: Paste with focus restore and the Accessibility denial path

**Files:**

- Create: `Sources/Stash/Paster.swift`
- Create: `Sources/Stash/PasteCoordinator.swift`
- Modify: `Sources/Stash/AppModel.swift`

**No automated tests.** Synthesised keystrokes and the Accessibility permission prompt cannot be unit-tested. Verified by the manual script in Step 4.

**Interfaces:**

- Consumes: `PanelController`, `ClipboardMonitor`, `Store`, `SettingsStore`.
- Produces:
  - `@MainActor enum Paster` with `static var isTrusted: Bool`, `static func promptForTrust()`, `static func openAccessibilitySettings()`, `static func synthesizeCommandV()`
  - `@MainActor final class PasteCoordinator` with `init(pasteboard: NSPasteboard = .general, monitor: ClipboardMonitor, panel: PanelController)`, `enum PasteOutcome: Equatable { case pasted; case copiedOnly }`, `@discardableResult func paste(_ item: ClipboardItem, imageStore: ImageStore) -> PasteOutcome`
  - `AppModel.paste(_:)` and `AppModel.accessibilityExplainer: String?`

- [ ] **Step 1: Implement `Paster`**

Create `Sources/Stash/Paster.swift`:

```swift
import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Accessibility is required *only* for this: synthesising the ⌘V keystroke after the
/// user picks an item. Monitoring, the hotkey and storage all work without it.
@MainActor
enum Paster {
    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system prompt. macOS only shows it once per app signature.
    static func promptForTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    static func synthesizeCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyCode = CGKeyCode(kVK_ANSI_V)

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyUp?.flags = .maskCommand

        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}
```

- [ ] **Step 2: Implement `PasteCoordinator`**

Create `Sources/Stash/PasteCoordinator.swift`:

```swift
import AppKit
import StashCore

/// The paste sequence from the design spec §4:
/// write to the pasteboard -> record the resulting changeCount as self-caused ->
/// close the panel -> restore focus -> synthesise ⌘V.
@MainActor
final class PasteCoordinator {
    enum PasteOutcome: Equatable {
        case pasted
        /// Accessibility was denied: the item is on the clipboard, the user presses ⌘V.
        case copiedOnly
    }

    private let pasteboard: NSPasteboard
    private let monitor: ClipboardMonitor
    private let panel: PanelController

    init(pasteboard: NSPasteboard = .general, monitor: ClipboardMonitor, panel: PanelController) {
        self.pasteboard = pasteboard
        self.monitor = monitor
        self.panel = panel
    }

    @discardableResult
    func paste(_ item: ClipboardItem, imageStore: ImageStore) -> PasteOutcome {
        write(item, imageStore: imageStore)
        monitor.markSelfCausedChange(pasteboard.changeCount)

        panel.hide(restoringFocus: true)

        guard Paster.isTrusted else { return .copiedOnly }

        // Give the previous app a moment to become frontmost before the keystroke lands.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            Paster.synthesizeCommandV()
        }
        return .pasted
    }

    private func write(_ item: ClipboardItem, imageStore: ImageStore) {
        pasteboard.clearContents()
        switch item.kind {
        case .text:
            pasteboard.setString(item.text ?? "", forType: .string)
        case .richText:
            // Declare both types up front — some receivers only see the first type
            // written after `clearContents()`.
            pasteboard.declareTypes([.rtf, .string], owner: nil)
            if let rtf = item.rtfData {
                pasteboard.setData(rtf, forType: .rtf)
            }
            // Plain text alongside RTF, so apps that cannot take RTF still paste something.
            pasteboard.setString(item.text ?? "", forType: .string)
        case .image:
            if let filename = item.imageFilename, let png = imageStore.data(forFilename: filename) {
                pasteboard.setData(png, forType: .png)
            }
        }
    }
}
```

- [ ] **Step 3: Wire paste into `AppModel`**

Add to `Sources/Stash/AppModel.swift`, inside `AppModel`:

```swift
    // `@ObservationIgnored` is required: the macro cannot rewrite a `lazy` stored property.
    @ObservationIgnored private(set) lazy var pasteCoordinator = PasteCoordinator(monitor: monitor, panel: panel)

    /// Set once when Accessibility is denied and the explainer has not been shown yet.
    var accessibilityExplainer: String?

    func paste(_ item: ClipboardItem) {
        let outcome = pasteCoordinator.paste(item, imageStore: store.imageStore)
        refresh()

        guard outcome == .copiedOnly else { return }
        Paster.promptForTrust()
        guard !settingsStore.settings.hasShownAccessibilityExplainer else { return }

        accessibilityExplainer = """
        Stash copied the item to your clipboard — press ⌘V to paste it.

        To have Stash paste for you automatically, grant Accessibility permission in \
        System Settings › Privacy & Security › Accessibility.
        """
        var settings = settingsStore.settings
        settings.hasShownAccessibilityExplainer = true
        settingsStore.settings = settings
    }
```

- [ ] **Step 4: Manual verification (no automated test exists for this)**

Temporarily give the panel something selectable so paste can be triggered before the real UI exists. In `Sources/Stash/StashApp.swift`, replace the placeholder content line:

```swift
            model.panel.setContent(
                Text("Panel content arrives in Task 12")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
```

with a temporary list:

```swift
            let temporaryModel = model
            model.panel.setContent(
                VStack(alignment: .leading) {
                    ForEach(temporaryModel.items.prefix(10), id: \.persistentModelID) { item in
                        Button(item.text ?? "(image)") { temporaryModel.paste(item) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            )
```

Run: `open "$(./scripts/make-app.sh)"`

**Path A — Accessibility granted:**

1. Copy three different strings in TextEdit.
2. Click into a fresh TextEdit document, place the caret.
3. Press ⌘⇧V, click one of the listed strings.
4. Expected: the panel closes, TextEdit regains focus, and the string is pasted at the caret.
5. Press ⌘⇧V again. Expected: **the pasted item did not create a duplicate row** — the same three items are listed (self-caused change suppression working).
6. Copy **bold** text from TextEdit (rich text), then paste it back from the panel into a rich-text TextEdit document. Expected: the bold formatting survives. Paste the same item into a plain-text document (Format › Make Plain Text). Expected: the text arrives with formatting stripped, not empty. If either drops, the `declareTypes([.rtf, .string], owner: nil)` call is in the wrong place — it must come immediately after `clearContents()` and before any `setData`/`setString`.

**Path B — Accessibility denied:**

1. System Settings › Privacy & Security › Accessibility → turn **off** the toggle for Stash (or remove it).
2. Relaunch Stash, press ⌘⇧V, click an item.
3. Expected: the panel closes, focus returns to TextEdit, **nothing is pasted automatically**, and the item is on the clipboard — pressing ⌘V manually pastes it. No crash, no silent nothing.

Re-grant the permission afterwards.

- [ ] **Step 5: Run the test suite (must still be green)**

Run: `swift test`
Expected: PASS — 55 tests pass, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add Sources/Stash
git commit -m "Add synthesised paste with focus restore and Accessibility denial fallback"
```

---

### Task 12: Panel UI — search, category tabs, list, keyboard navigation

**Files:**

- Create: `Sources/Stash/Views/PanelBackground.swift`
- Create: `Sources/Stash/Views/ItemRow.swift`
- Create: `Sources/Stash/Views/PanelView.swift`
- Modify: `Sources/Stash/StashApp.swift`
- Modify: `Sources/Stash/AppModel.swift`

**No automated tests.** Panel appearance and key handling are manual per spec §7. Verified by the script in Step 6.

**Interfaces:**

- Consumes: `AppModel` (Tasks 9–11).
- Produces:
  - `struct PanelBackground: NSViewRepresentable` — an `NSVisualEffectView` with `material: .hudWindow`, `blendingMode: .behindWindow`
  - `struct ItemRow: View` with `let item: ClipboardItem`, `let isSelected: Bool`, `let imageStore: ImageStore`, `let onTogglePin: () -> Void`
  - `struct PanelView: View` with `let model: AppModel`
  - `AppModel.selectedIndex: Int`, `AppModel.moveSelection(by:)`, `AppModel.pasteSelected()`, `AppModel.selectedItem: ClipboardItem?`

- [ ] **Step 1: Add selection state to `AppModel`**

Add to `Sources/Stash/AppModel.swift`, inside `AppModel`:

```swift
    var selectedIndex = 0

    var selectedItem: ClipboardItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + delta, 0), items.count - 1)
    }

    func pasteSelected() {
        guard let item = selectedItem else { return }
        paste(item)
    }
```

And in `refresh()`, clamp the selection after reloading. Replace the body of `refresh()`:

```swift
    func refresh() {
        do {
            items = try store.items(matching: searchText, kind: kindFilter)
        } catch {
            items = []
            statusMessage = "Could not read history: \(error.localizedDescription)"
        }
        selectedIndex = items.isEmpty ? 0 : min(selectedIndex, items.count - 1)
    }
```

- [ ] **Step 2: Implement the panel background**

Create `Sources/Stash/Views/PanelBackground.swift`:

```swift
import AppKit
import SwiftUI

/// The real system material behind the panel, not a simulated blur.
/// Task 15 swaps this for the Liquid Glass material once the exact API is confirmed;
/// `NSVisualEffectView` is the known-good primitive to build against until then.
struct PanelBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
```

- [ ] **Step 3: Implement the row view**

Create `Sources/Stash/Views/ItemRow.swift`:

```swift
import AppKit
import SwiftUI
import StashCore

struct ItemRow: View {
    let item: ClipboardItem
    let isSelected: Bool
    let imageStore: ImageStore
    let onTogglePin: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(preview)
                    .lineLimit(2)
                    .font(.body)
                Text(item.lastCopiedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(action: onTogglePin) {
                Image(systemName: item.isPinned ? "pin.fill" : "pin")
            }
            .buttonStyle(.plain)
            .foregroundStyle(item.isPinned ? Color.accentColor : Color.secondary)
            .help(item.isPinned ? "Unpin" : "Pin (exempt from the 500-item cap)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? Color.accentColor.opacity(0.25) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private var preview: String {
        switch item.kind {
        case .image: "Image"
        case .text, .richText:
            (item.text ?? "")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @ViewBuilder
    private var icon: some View {
        if item.kind == .image,
           let filename = item.imageFilename,
           let data = imageStore.data(forFilename: filename),
           let nsImage = NSImage(data: data) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if item.kind == .image {
            // Spec §6: a row whose image file is missing renders a placeholder.
            Image(systemName: "photo.badge.exclamationmark")
                .foregroundStyle(.secondary)
        } else {
            Image(systemName: item.kind == .richText ? "textformat" : "text.alignleft")
                .foregroundStyle(.secondary)
        }
    }
}
```

- [ ] **Step 4: Implement the panel view**

Create `Sources/Stash/Views/PanelView.swift`:

```swift
import SwiftUI
import StashCore

struct PanelView: View {
    @Bindable var model: AppModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            categoryTabs
            Divider()
            list
            if let message = model.statusMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .background(PanelBackground().ignoresSafeArea())
        .onAppear { searchFocused = true }
        // Live filtering. This replaces the `didSet` observers that @Observable removes.
        .onChange(of: model.searchText) { model.refresh() }
        .onChange(of: model.kindFilter) { model.refresh() }
        // Local event monitor installed on panel show and removed on hide. This is
        // necessary because a focused TextField consumes arrow/return/escape before
        // SwiftUI's `.onKeyPress` can see them. See PanelController.installKeyMonitor.
        .onAppear {
            model.panel.installKeyMonitor(
                onDown: { model.moveSelection(by: 1) },
                onUp: { model.moveSelection(by: -1) },
                onReturn: { model.pasteSelected() },
                onEscape: { model.panel.hide(restoringFocus: true) }
            )
        }
        .onDisappear { model.panel.uninstallKeyMonitor() }
        .alert(
            "Grant Accessibility to paste automatically",
            isPresented: Binding(
                get: { model.accessibilityExplainer != nil },
                set: { if !$0 { model.accessibilityExplainer = nil } }
            )
        ) {
            Button("Open System Settings") { Paster.openAccessibilitySettings() }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.accessibilityExplainer ?? "")
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $model.searchText)
                .textFieldStyle(.plain)
                .focused($searchFocused)
        }
        .padding(10)
    }

    private var categoryTabs: some View {
        Picker("", selection: $model.kindFilter) {
            Text("All").tag(ItemKind?.none)
            ForEach(ItemKind.allCases, id: \.self) { kind in
                Text(kind.displayName).tag(ItemKind?.some(kind))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(model.items.enumerated()), id: \.element.persistentModelID) { index, item in
                        ItemRow(
                            item: item,
                            isSelected: index == model.selectedIndex,
                            imageStore: model.store.imageStore,
                            onTogglePin: { model.togglePin(item) }
                        )
                        .id(index)
                        .onTapGesture { model.selectedIndex = index; model.paste(item) }
                        .contextMenu {
                            Button(item.isPinned ? "Unpin" : "Pin") { model.togglePin(item) }
                            Button("Delete", role: .destructive) { model.delete(item) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            .onChange(of: model.selectedIndex) { _, index in
                proxy.scrollTo(index, anchor: .center)
            }
        }
    }
}
```

- [ ] **Step 5: Install the real panel content**

In `Sources/Stash/StashApp.swift`, replace the temporary list block from Task 11 Step 4 with:

```swift
            model.panel.setContent(PanelView(model: model))
```

- [ ] **Step 6: Manual verification (no automated test exists for this)**

Run: `open "$(./scripts/make-app.sh)"`

1. Copy five different strings, one RTF selection (bold text from TextEdit) and one screenshot (⌘⇧4).
2. Press ⌘⇧V. Expected: seven rows, newest first, translucent background showing what is behind the panel, the search field already focused.
3. Type part of one string. Expected: the list filters live as you type; the image row disappears (images have no text).
4. Clear the search, click **Image**. Expected: only the screenshot row, showing a thumbnail.
5. Click **All**, press ↓ ↓ ↓, press Enter. Expected: the fourth row's content is pasted into the app you were in. (The local event monitor in `PanelController` intercepts these keys before the `TextField` can consume them.)
6. Press ⌘⇧V, click a row's pin icon. Expected: the icon fills in. Press ⌘⇧V again — it is still pinned.
7. Press ⌘⇧V, press Escape. Expected: the panel closes and focus returns.
8. Right-click a row → Delete. Expected: the row disappears.

- [ ] **Step 7: Run the test suite (must still be green)**

Run: `swift test`
Expected: PASS — 55 tests pass, 0 failures.

- [ ] **Step 8: Commit**

```bash
git add Sources/Stash
git commit -m "Add panel UI with live search, category tabs and keyboard navigation"
```

---

### Task 13: Settings — hotkey rebinding and the exclude list

**Files:**

- Create: `Sources/Stash/Views/SettingsView.swift`
- Modify: `Sources/Stash/StashApp.swift` (remove the stub `SettingsView` added in Task 9)

**No automated tests** for the recorder itself (it depends on live key events); the settings _persistence_ is already covered by `SettingsStoreTests` from Task 9. Verified by the script in Step 4.

**Interfaces:**

- Consumes: `AppModel`, `HotkeyShortcut`, `SettingsStore`.
- Produces: `struct SettingsView: View` with `@Bindable var model: AppModel`; `struct ShortcutRecorder: NSViewRepresentable` with `let current: HotkeyShortcut`, `let onRecord: (HotkeyShortcut) -> Void`.

- [ ] **Step 1: Remove the stub**

Delete this block from the bottom of `Sources/Stash/StashApp.swift`:

```swift
// Replaced by Views/SettingsView.swift in Task 13.
struct SettingsView: View {
    let model: AppModel
    var body: some View {
        Text("Settings").padding(40)
    }
}
```

And change the call site in the `Settings` scene from `SettingsView(model: model)` to the same call — the signature is unchanged, so no edit is needed there.

- [ ] **Step 2: Implement the shortcut recorder**

Create `Sources/Stash/Views/SettingsView.swift` with the recorder first:

```swift
import AppKit
import Carbon.HIToolbox
import SwiftUI
import StashCore

/// Captures the next key-with-modifiers the user presses and reports it as a Carbon
/// shortcut. An NSView is used because SwiftUI has no way to observe a raw key event
/// with its modifier mask before the system interprets it.
struct ShortcutRecorder: NSViewRepresentable {
    let current: HotkeyShortcut
    let onRecord: (HotkeyShortcut) -> Void

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.onRecord = onRecord
        view.title = current.displayString
        return view
    }

    func updateNSView(_ nsView: RecorderView, context: Context) {
        nsView.onRecord = onRecord
        nsView.title = current.displayString
        nsView.needsDisplay = true
    }

    final class RecorderView: NSView {
        var onRecord: ((HotkeyShortcut) -> Void)?
        var title: String = ""
        private var isRecording = false

        override var acceptsFirstResponder: Bool { true }
        override var intrinsicContentSize: NSSize { NSSize(width: 140, height: 24) }

        override func draw(_ dirtyRect: NSRect) {
            let text = isRecording ? "Press a shortcut…" : title
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: isRecording ? NSColor.secondaryLabelColor : NSColor.labelColor,
            ]
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
            path.stroke()
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                withAttributes: attributes
            )
        }

        override func mouseDown(with event: NSEvent) {
            isRecording = true
            window?.makeFirstResponder(self)
            needsDisplay = true
        }

        override func keyDown(with event: NSEvent) {
            guard isRecording else { super.keyDown(with: event); return }
            isRecording = false
            needsDisplay = true

            var carbonModifiers: UInt32 = 0
            if event.modifierFlags.contains(.command) { carbonModifiers |= UInt32(cmdKey) }
            if event.modifierFlags.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
            if event.modifierFlags.contains(.option) { carbonModifiers |= UInt32(optionKey) }
            if event.modifierFlags.contains(.control) { carbonModifiers |= UInt32(controlKey) }

            // A bare key with no modifiers would be unusable as a global shortcut.
            guard carbonModifiers != 0 else { return }
            onRecord?(HotkeyShortcut(keyCode: UInt32(event.keyCode), modifiers: carbonModifiers))
        }
    }
}
```

- [ ] **Step 3: Implement the settings view**

Append to `Sources/Stash/Views/SettingsView.swift`:

```swift
struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var newBundleID = ""
    @State private var selection: String?

    var body: some View {
        Form {
            Section("Shortcut") {
                LabeledContent("Open Stash") {
                    ShortcutRecorder(current: model.currentShortcut) { shortcut in
                        model.updateShortcut(shortcut)
                    }
                    .frame(width: 140, height: 24)
                }

                if let error = model.hotkeyError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }

                Text("""
                ⌘⇧V is the standard Paste and Match Style shortcut in most apps; binding it here \
                shadows that system-wide while Stash runs. ⌥⌘V is the recommended alternative.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)

                Button("Use ⌥⌘V instead") {
                    model.updateShortcut(.optionCommandV)
                }
            }

            Section("Never record from these apps") {
                Text("""
                Matched on bundle identifier. This is best-effort: macOS does not report which \
                app wrote to the clipboard, so Stash infers it from the frontmost app. A copy made \
                during an app switch, or by a background app, may be attributed incorrectly.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)

                List(selection: $selection) {
                    ForEach(model.settingsStore.settings.excludedBundleIDs, id: \.self) { id in
                        Text(id).tag(id)
                    }
                }
                .frame(minHeight: 120)

                HStack {
                    TextField("com.example.app", text: $newBundleID)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") { addBundleID() }
                        .disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Remove") { removeSelected() }
                        .disabled(selection == nil)
                }
            }

            Section("History") {
                LabeledContent("Items", value: "\(model.items.count) shown, cap \(Store.itemCap) unpinned")
                Button("Clear history…", role: .destructive) {
                    try? model.store.deleteAll()
                    model.refresh()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 560)
    }

    private func addBundleID() {
        let trimmed = newBundleID.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var ids = model.settingsStore.settings.excludedBundleIDs
        guard !ids.contains(trimmed) else { newBundleID = ""; return }
        ids.append(trimmed)
        model.applyExcludedBundleIDs(ids)
        newBundleID = ""
    }

    private func removeSelected() {
        guard let selection else { return }
        var ids = model.settingsStore.settings.excludedBundleIDs
        ids.removeAll { $0 == selection }
        model.applyExcludedBundleIDs(ids)
        self.selection = nil
    }
}
```

- [ ] **Step 4: Manual verification (no automated test exists for the recorder)**

Run: `open "$(./scripts/make-app.sh)"`, then menu bar icon → Settings…

1. Expected: the shortcut field shows **⌘⇧V**, and the trade-off note about Paste and Match Style is visible.
2. Click **Use ⌥⌘V instead**. Expected: the field shows ⌥⌘V. Press ⌥⌘V anywhere → the panel opens. Press ⌘⇧V → it does not.
3. Click the shortcut field, press ⌃⌥S. Expected: the field shows ⌃⌥S and that combination now opens the panel.
4. Click the field and press **⌘Space** (Spotlight). Expected: an orange warning line reading "⌘Space is reserved by macOS for Spotlight. Pick a different shortcut." **It must not fail silently**, and ⌘Space must still open Spotlight.
   Repeat with **⌘⇧4**. Expected: the same warning naming screenshots, and ⌘⇧4 still takes a screenshot.
5. Set it back to ⌘⇧V.
6. In the exclude list, add `com.apple.Notes`. Copy some text from Notes, then press ⌘⇧V. Expected: the Notes text is **not** in the list. Copy from Safari → it is.
7. Remove `com.apple.Notes`, quit and relaunch Stash, open Settings. Expected: the list is empty and the shortcut is still ⌘⇧V — settings persisted.

- [ ] **Step 5: Run the test suite (must still be green)**

Run: `swift test`
Expected: PASS — 55 tests pass, 0 failures.

- [ ] **Step 6: Commit**

```bash
git add Sources/Stash
git commit -m "Add settings with hotkey rebinding, conflict reporting and exclude list"
```

---

### Task 14: Launch reconciliation and corrupt-database recovery

**Files:**

- Create: `Sources/StashCore/Reconciler.swift`
- Create: `Sources/StashCore/StoreBootstrap.swift`
- Modify: `Sources/Stash/AppModel.swift`
- Test: `Tests/StashCoreTests/ReconcilerTests.swift`
- Test: `Tests/StashCoreTests/StoreBootstrapTests.swift`

**Interfaces:**

- Consumes: `Store`, `ImageStore`, `StashPaths`.
- Produces:
  - `public struct ReconciliationReport: Equatable, Sendable { public let removedRows: Int; public let deletedFiles: Int }`
  - `@MainActor public enum Reconciler` with `static func reconcile(store: Store) throws -> ReconciliationReport`
  - `public enum StoreBootstrap` with `enum Outcome: Equatable, Sendable { case opened; case recovered(movedTo: URL) }` and `@MainActor static func open(supportDirectory: URL, now: Date) throws -> (store: Store, outcome: Outcome)`

- [ ] **Step 1: Write the failing reconciliation tests**

Create `Tests/StashCoreTests/ReconcilerTests.swift`:

```swift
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
```

- [ ] **Step 2: Write the failing bootstrap tests**

Create `Tests/StashCoreTests/StoreBootstrapTests.swift`:

```swift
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
    try Data(repeating: 0xAB, count: 4096).write(to: storeURL)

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
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `swift test --filter reconcileRemovesRowsWhoseImageFileIsGone`
Expected: FAIL — compile error, `cannot find 'Reconciler' in scope`.

- [ ] **Step 4: Implement `Reconciler`**

Create `Sources/StashCore/Reconciler.swift`:

```swift
import Foundation
import os

public struct ReconciliationReport: Equatable, Sendable {
    public let removedRows: Int
    public let deletedFiles: Int

    public init(removedRows: Int, deletedFiles: Int) {
        self.removedRows = removedRows
        self.deletedFiles = deletedFiles
    }

    public var isClean: Bool { removedRows == 0 && deletedFiles == 0 }
}

/// Run once at launch. Rows and files can drift apart if the app is killed between the
/// two writes, or if a file is removed outside the app.
@MainActor
public enum Reconciler {
    private static let log = Logger(subsystem: "com.debsnil.stash", category: "reconcile")

    public static func reconcile(store: Store) throws -> ReconciliationReport {
        let items = try store.allItems()
        let onDisk = try store.imageStore.existingFilenames()

        var referenced = Set<String>()
        var removedRows = 0

        for item in items {
            guard let filename = item.imageFilename else { continue }
            // Pinned items are never removed or evicted during reconciliation —
            // their files are preserved even if the row becomes inconsistent.
            // The user can unpin and remove them manually.
            if onDisk.contains(filename) {
                referenced.insert(filename)
            } else if !item.isPinned {
                log.notice("Removing unpinned row whose image file is missing: \(filename)")
                try store.delete(item)
                removedRows += 1
            }
            // Pinned items with missing files are left alone.
        }

        var deletedFiles = 0
        for filename in onDisk.subtracting(referenced) {
            log.notice("Deleting orphaned image file: \(filename)")
            try store.imageStore.delete(filename: filename)
            deletedFiles += 1
        }

        return ReconciliationReport(removedRows: removedRows, deletedFiles: deletedFiles)
    }
}
```

Pinned items are included in `referenced` when their file exists on disk, so the orphaned-files loop never deletes them. Pinned items whose file is missing are left alone — the row stays with a broken reference until the user unpinned and removes it manually.

- [ ] **Step 5: Implement `StoreBootstrap`**

Create `Sources/StashCore/StoreBootstrap.swift`:

```swift
import Foundation
import os
import SwiftData

/// Opens the store, or recovers from an unreadable one by moving it aside.
/// Never crash-loops: a corrupt database costs history, not the app.
public enum StoreBootstrap {
    public enum Outcome: Equatable, Sendable {
        case opened
        case recovered(movedTo: URL)
    }

    private static let log = Logger(subsystem: "com.debsnil.stash", category: "bootstrap")

    @MainActor
    public static func open(supportDirectory: URL, now: Date) throws -> (store: Store, outcome: Outcome) {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let imageStore = try ImageStore(directory: StashPaths.imagesDirectory(in: supportDirectory))
        let storeURL = StashPaths.storeURL(in: supportDirectory)

        do {
            let container = try Store.container(at: storeURL)
            let store = Store(container: container, imageStore: imageStore)
            // SwiftData can build a container lazily and only fail on first access, so
            // probe with a real fetch inside the `do` — otherwise a corrupt database
            // returns `.opened` here and throws somewhere the recovery path cannot see.
            _ = try store.allItems()
            return (store, .opened)
        } catch {
            log.error("Store unreadable, moving aside: \(error.localizedDescription)")
            let movedTo = try moveAside(storeURL: storeURL, in: supportDirectory, now: now)
            let container = try Store.container(at: storeURL)
            let store = Store(container: container, imageStore: imageStore)
            _ = try store.allItems()
            return (store, .recovered(movedTo: movedTo))
        }
    }

    /// Moves the database and its SQLite sidecars into `Stash-corrupt-<date>/`.
    private static func moveAside(storeURL: URL, in supportDirectory: URL, now: Date) throws -> URL {
        let fileManager = FileManager.default
        var destination = supportDirectory.appending(
            path: StashPaths.corruptStoreName(for: now),
            directoryHint: .isDirectory
        )
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = supportDirectory.appending(
                path: "\(StashPaths.corruptStoreName(for: now))-\(suffix)",
                directoryHint: .isDirectory
            )
            suffix += 1
        }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        let base = storeURL.lastPathComponent
        for name in [base, "\(base)-shm", "\(base)-wal"] {
            let source = supportDirectory.appending(path: name, directoryHint: .notDirectory)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try fileManager.moveItem(
                at: source,
                to: destination.appending(path: name, directoryHint: .notDirectory)
            )
        }
        return destination
    }
}
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `swift test`
Expected: PASS — 62 tests pass, 0 failures.

If `corruptStoreIsMovedAsideAndAFreshOneStarts` fails because `ModelContainer` succeeded on garbage bytes, replace the garbage with a valid-but-wrong SQLite file: write `Data("SQLite format 3\0".utf8) + Data(repeating: 0, count: 4096)` instead. Do not weaken the assertion that recovery happened.

- [ ] **Step 7: Use bootstrap and reconciliation at launch**

In `Sources/Stash/AppModel.swift`, replace the body of `static func live()`:

```swift
    static func live() throws -> AppModel {
        let support = StashPaths.supportDirectory(base: try StashPaths.defaultBaseDirectory())
        let (store, outcome) = try StoreBootstrap.open(supportDirectory: support, now: Date())
        let settingsStore = SettingsStore(url: StashPaths.settingsURL(in: support))

        let monitor = ClipboardMonitor(
            pasteboard: SystemPasteboard(),
            store: store,
            frontmostBundleID: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        )

        let model = AppModel(store: store, monitor: monitor, settingsStore: settingsStore)
        monitor.onError = { [weak model] error in
            model?.statusMessage = "Could not save clipboard item: \(error.localizedDescription)"
        }

        if case .recovered(let movedTo) = outcome {
            model.statusMessage = "Your history could not be read and was moved to \(movedTo.lastPathComponent). Starting fresh."
        }

        let report = try Reconciler.reconcile(store: store)
        if !report.isClean {
            model.refresh()
        }

        return model
    }
```

- [ ] **Step 8: Manual verification of recovery**

1. Quit Stash.
2. Corrupt the database: `printf 'garbage' > ~/Library/Application\ Support/Stash/Stash.store`
3. Run: `open "$(./scripts/make-app.sh)"`
4. Expected: Stash starts, does not crash, and `ls ~/Library/Application\ Support/Stash/` shows a `Stash-corrupt-<today>` directory. History is empty and new copies are recorded normally.
5. Delete an image file by hand: `rm ~/Library/Application\ Support/Stash/images/*.png` while Stash is quit, then relaunch. Expected: no image rows remain in the panel; no crash.

- [ ] **Step 9: Commit**

```bash
git add Sources Tests
git commit -m "Add launch reconciliation and corrupt-store recovery"
```

---

### Task 15: Liquid Glass panel material

**Files:**

- Modify: `Sources/Stash/Views/PanelBackground.swift`
- Modify: `Sources/Stash/Views/PanelView.swift`
- Modify: `Sources/Stash/PanelController.swift`

**No automated tests.** Appearance is manual per spec §7.

This is deliberately the last task and deliberately small. Everything before it works against `NSVisualEffectView`, which is the known-good primitive. This task swaps in the macOS 26 system glass material and nothing else, so if the API differs from what is written here, only this task changes.

**Interfaces:**

- Consumes: `PanelView`, `PanelBackground`, `PanelController`.
- Produces: no new public API. `PanelBackground` becomes a SwiftUI view using the system glass material; `PanelController` makes the panel background transparent so the material shows through.

- [ ] **Step 1: Confirm the macOS 26 API before writing code**

Do not guess the modifier name. Confirm the exact SwiftUI glass API available in the macOS 26 SDK on this machine:

Run: `xcrun --sdk macosx --show-sdk-version`
Run: `grep -rn "glassEffect" "$(xcrun --sdk macosx --show-sdk-path)/System/Library/Frameworks/SwiftUI.framework/Modules/SwiftUI.swiftmodule/" 2>/dev/null | head -20`

If that yields nothing, try the interface files:

Run: `find "$(xcrun --sdk macosx --show-sdk-path)" -name "*.swiftinterface" -path "*SwiftUI*" -exec grep -l "glass" {} \; 2>/dev/null | head`

Write down the exact symbol and signature you find. If **no** glass API is found in the SDK, stop here, keep `NSVisualEffectView`, and record that in the commit message — do not invent an API.

- [ ] **Step 2: Make the panel window transparent**

In `Sources/Stash/PanelController.swift`, add these three lines in `init()` after `panel.isFloatingPanel = true`:

```swift
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
```

- [ ] **Step 3: Replace the background with the system material**

Replace the whole contents of `Sources/Stash/Views/PanelBackground.swift` with the version below, substituting the exact modifier confirmed in Step 1 where indicated:

```swift
import AppKit
import SwiftUI

/// The real macOS 26 system glass material, not a simulated blur.
/// `AppKitMaterial` is kept as the fallback for any surface where the SwiftUI
/// glass modifier is not applicable.
struct PanelBackground: View {
    var body: some View {
        // Use the exact modifier confirmed in Step 1. As of the macOS 26 SDK this is
        // `.glassEffect(_:in:)` on a shape-filling view:
        Color.clear
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

/// Retained fallback: the pre-Liquid-Glass system material.
struct AppKitMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
```

If Step 1 found a different symbol, use that symbol here instead. If Step 1 found nothing, revert this file to the Task 12 version and skip to Step 6.

- [ ] **Step 4: Round the panel content to match**

In `Sources/Stash/Views/PanelView.swift`, replace:

```swift
        .background(PanelBackground().ignoresSafeArea())
```

with:

```swift
        .background(PanelBackground().ignoresSafeArea())
        .clipShape(RoundedRectangle(cornerRadius: 16))
```

- [ ] **Step 5: Build and verify it compiles**

Run: `swift build`
Expected: builds with no errors. If the glass modifier does not resolve, revert `PanelBackground.swift` to the Task 12 `NSVisualEffectView` version, rebuild, and note it in the commit message rather than forcing it.

- [ ] **Step 6: Manual verification**

Run: `open "$(./scripts/make-app.sh)"`

1. Open a colourful window (a photo, a website) and press ⌘⇧V over it.
2. Expected: the panel has rounded corners with no square opaque border, and the colours behind it are visible through the material with the system's specular edge treatment.
3. Switch macOS between Light and Dark appearance with the panel open. Expected: the material follows the system appearance without a relaunch.
4. Move the panel over a white background and a black background. Expected: text stays legible in both.

- [ ] **Step 7: Run the test suite (must still be green)**

Run: `swift test`
Expected: PASS — 62 tests pass, 0 failures.

- [ ] **Step 8: Commit**

```bash
git add Sources/Stash
git commit -m "Use the macOS 26 system glass material for the panel"
```

---

## Done Criteria

The implementation is complete when all of the following hold:

- `swift test` passes with 62 tests, 0 failures.
- `./scripts/make-app.sh` produces a launchable `Stash.app` with a menu bar icon and no Dock icon.
- ⌘V pastes normally in every app, at all times, with Stash running.
- ⌘⇧V opens the panel without stealing focus from the app behind it; Escape closes it and returns focus.
- Copying text, bold RTF and a screenshot each produce one correctly-typed row; re-copying any of them promotes rather than duplicates.
- Typing in the panel filters live; the category tabs narrow to text / rich text / image.
- Enter on a selection pastes into the app that had focus, and the paste does not re-record itself.
- A pinned item survives 500+ subsequent copies.
- Content copied from a password manager (concealed marker) never appears in history.
- With Accessibility denied, selecting an item still copies it and shows the one-time explainer.
- Corrupting `Stash.store` and relaunching produces a `Stash-corrupt-<date>` directory and a working empty history.

---

## Self-Review Notes

Checked against the spec:

- §2 Captures — Tasks 6 (extraction), 3 (storage). RTF **and HTML** both land as `.richText`; HTML is converted to RTF once at extraction so there is a single rich-text shape. Files/folders deliberately excluded.
- §2 Interaction — ⌘V untouched (global constraint, verified in Task 10 Step 5 item 5); ⌘⇧V panel (Task 10); menu bar, no Dock icon (Task 9, `LSUIElement`).
- §2 History — persistence (Task 3), 500-item cap (Task 4), pin exemption (Tasks 4, 5), search (Task 4), category filter (Tasks 4, 12).
- §2 Privacy — concealed/transient markers and bundle-ID exclude list (Task 7), user-editable (Task 13).
- §4 Capture flow — 0.2 s poll, self-caused skip, type preference, dedupe, image files (Tasks 6, 8, 3).
- §4 Paste flow — all six steps in Task 11.
- §5.1 Dedupe — promotion preserving `createdAt` and `isPinned` (Task 3).
- §5.2 Privacy — Task 7; best-effort caveat surfaced in the Settings copy (Task 13).
- §5.3 Self-caused writes — Tasks 8 and 11.
- §5.4 Two budgets — Tasks 4 and 5, both with pin exemption; eviction deletes files.
- §5.5 Hotkey — default ⌘⇧V, configurable, ⌥⌘V one-click alternative, trade-off stated in the UI (Tasks 10, 13).
- §5.6 Permissions — Task 11, both paths.
- §6 Error handling — all five rows: Accessibility denied (11), missing image file (12 placeholder, 14 reconcile), corrupt DB (14), hotkey conflict (13), oversized image (6, 8).
- §7 Testing — every "unit-testable" item has a test task; every "manual only" item has a manual script and explicitly no fake test.
- §8 Storage layout and schema versioning from v1 — Tasks 1, 3, 14.
- §10 Environment — Global Constraints.

Type consistency: `Store.record(_:sourceBundleID:at:)`, `Store.items(matching:kind:)`, `Store.setPinned(_:on:)`, `ImageStore.data(forFilename:)`, `ClipboardMonitor.tick(now:)`, `ClipboardMonitor.markSelfCausedChange(_:)`, `PanelController.hide(restoringFocus:)`, `HotkeyShortcut.displayString` are used with identical spelling in every task that references them.

---

## Session Notes — Aug 5, 2026 (ses_0325d3420ffeSLUY7OQ7u4Oo0M)

### Completed this session

1. **Screenshot capture bug fixed** — `ContentExtractor.pngData(from:)` now calls `PasteboardReading.image()` which uses `NSImage(pasteboard:)` as the primary decode path. `NSImage(pasteboard:)` internally uses `CGImageSource` which handles macOS 26 TIFF variants that `NSBitmapImageRep(data:)` alone rejects. Falls back to `NSBitmapImageRep(data:)` on `.tiff` and `.png` types directly.

2. **Protocol seam extended** — `PasteboardReading` now includes `func image() -> NSImage?`. `SystemPasteboard.image()` calls `NSImage(pasteboard: pasteboard)`. `FakePasteboard.image()` returns `nil`.

3. **PanelBackground.swift cleaned** — Simplified to a single `Color.clear` with `.glassEffect(.regular, in: .rect(cornerRadius: 16))`. Removed all duplicate code.

4. **Timestamp granularity improved** — `ItemRow` now uses `.relative(presentation: .numeric)` which shows "2 mins ago" instead of "2s ago" for recent items.

5. **App built and tested** — `swift build` compiles cleanly. `swift test` passes all 62 tests. `./scripts/make-app.sh` produces a launchable `Stash.app`.

### Remaining work

- **Divider lines** between header, category tabs, and list sections not yet rendered consistently.
- **Close button** in panel header still uses `.thinMaterial` circle — may need visual refinement.
- **Manual verification** of screenshot capture with actual ⌘⇧4 screenshots (automated tests use synthetic PNG data only).
- **Plan steps 1–8 (Task 15)** are fully implemented but not yet marked complete or committed separately.
