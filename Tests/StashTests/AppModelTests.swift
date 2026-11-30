import AppKit
import Foundation
import StashCore
import Testing
@testable import Stash

/// A model over an in-memory store holding `item-0` (oldest) … `item-<n-1>` (newest),
/// so `items` lists them newest first: row 0 is `item-<n-1>`.
@MainActor
private func makeModel(itemCount: Int = 5) throws -> (AppModel, URL) {
    let dir = FileManager.default.temporaryDirectory
        .appending(path: "StashTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    let images = try ImageStore(directory: dir.appending(path: "images"))
    let store = Store(container: try Store.inMemoryContainer(), imageStore: images)
    // A private pasteboard: the monitor is never started, but nothing here may
    // ever touch the user's real clipboard.
    let monitor = ClipboardMonitor(
        pasteboard: SystemPasteboard(pasteboard: NSPasteboard(name: .init("StashTests-\(UUID())"))),
        store: store,
        frontmostBundleID: { nil }
    )
    let settings = SettingsStore(url: dir.appending(path: "settings.json"))
    for index in 0..<itemCount {
        try store.record(.text("item-\(index)"), sourceBundleID: nil,
                         at: Date(timeIntervalSinceNow: Double(index - itemCount)))
    }
    let model = AppModel(store: store, monitor: monitor, settingsStore: settings)
    model.refresh()
    return (model, dir)
}

@MainActor
private func texts(_ items: [ClipboardItem]) -> [String] {
    items.compactMap(\.text)
}

@MainActor
@Suite struct AppModelSelectionTests {
    @Test func cursorAloneIsTheSelection() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(texts(model.selectedItems) == ["item-4"])
        #expect(model.selectionCount == 1)
    }

    @Test func commandClickAddsToTheCursorRow() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.toggleSelection(at: 2)
        #expect(texts(model.selectedItems) == ["item-4", "item-2"])
        #expect(model.selectedIndex == 2)
    }

    @Test func commandClickRemovesButNeverEmptiesTheSelection() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.toggleSelection(at: 2)
        model.toggleSelection(at: 2)
        #expect(texts(model.selectedItems) == ["item-4"])
        model.toggleSelection(at: 0)   // the last selected row stays selected
        #expect(texts(model.selectedItems) == ["item-4"])
    }

    @Test func shiftExtendsFromTheAnchorInBothDirections() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.selectOnly(at: 3)
        model.extendSelection(to: 1)
        #expect(texts(model.selectedItems) == ["item-3", "item-2", "item-1"])
        #expect(model.selectedIndex == 1)

        model.moveSelection(by: 1, extending: true)
        #expect(texts(model.selectedItems) == ["item-3", "item-2"])
    }

    @Test func outOfRangeIndicesAreIgnored() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.toggleSelection(at: 99)
        model.extendSelection(to: -1)
        model.selectOnly(at: 5)
        #expect(model.selectedIndex == 0)
        #expect(texts(model.selectedItems) == ["item-4"])
    }

    /// The view runs `resetSelection()` then `refresh()` when the search or the
    /// filter changes. A stale cursor index would otherwise point into the new list.
    @Test func searchChangeResetsToRowZero() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.selectOnly(at: 3)
        model.extendSelection(to: 4)
        // Matches every row, so only the reset — not clamping — can move the cursor.
        model.searchText = "item-"
        model.resetSelection()
        model.refresh()

        #expect(model.selectedIndex == 0)
        #expect(texts(model.selectedItems) == ["item-4"])
    }

    @Test func refreshDropsSelectedRowsTheFilterHides() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.toggleSelection(at: 1)   // item-4 and item-3
        model.searchText = "item-4"
        model.refresh()                // no reset: this is the pin/delete/capture path

        #expect(texts(model.selectedItems) == ["item-4"])
    }

    @Test func clampsTheCursorWhenTheListShrinks() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.selectOnly(at: 4)
        model.searchText = "item-3"
        model.refresh()
        #expect(model.selectedIndex == 0)
    }
}

@MainActor
@Suite struct AppModelDeleteTests {
    @Test func multiDeleteSkipsPinnedItems() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Pin item-2; pinned rows sort first, so the list is item-2, item-4, item-3, …
        model.togglePin(model.items[2])
        #expect(texts(model.items).first == "item-2")

        model.selectOnly(at: 0)
        model.extendSelection(to: 2)   // item-2 (pinned), item-4, item-3
        model.deleteSelected()

        #expect(texts(model.items) == ["item-2", "item-1", "item-0"])
        #expect(model.statusMessage?.contains("1 pinned kept") == true)
    }

    @Test func singlePinnedRowStillDeletes() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.togglePin(model.items[0])
        model.selectOnly(at: 0)
        model.deleteSelected()

        #expect(!texts(model.items).contains("item-4"))
        #expect(model.items.count == 4)
    }
}

@MainActor
@Suite struct AppModelExpiryTests {
    /// Items recorded 1–5 s ago are all younger than a day, so they are backdated
    /// by rewriting `lastCopiedAt`.
    private func backdate(_ model: AppModel, daysAgo: [Int]) throws {
        for (item, days) in zip(model.items, daysAgo) {
            item.lastCopiedAt = Date(timeIntervalSinceNow: -Double(days) * 86_400)
        }
        try model.store.save()
    }

    @Test func turningExpiryOnThatWouldDeleteAsksFirst() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try backdate(model, daysAgo: [0, 1, 10, 20, 30])

        model.requestExpiryChange(enabled: true, days: 7)

        #expect(model.pendingExpiryChange == .init(enabled: true, days: 7, deleteCount: 3))
        #expect(!model.settingsStore.settings.expiryEnabled)
        #expect(model.items.count == 5)
    }

    @Test func confirmingAppliesAndDeletes() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try backdate(model, daysAgo: [0, 1, 10, 20, 30])

        model.requestExpiryChange(enabled: true, days: 7)
        model.confirmPendingExpiryChange()

        #expect(model.pendingExpiryChange == nil)
        #expect(model.settingsStore.settings.expiryEnabled)
        #expect(model.settingsStore.settings.expiryDays == 7)
        #expect(model.items.count == 2)
    }

    @Test func cancellingLeavesSettingsAndHistoryAlone() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        try backdate(model, daysAgo: [0, 1, 10, 20, 30])

        model.requestExpiryChange(enabled: true, days: 7)
        model.cancelPendingExpiryChange()

        #expect(model.pendingExpiryChange == nil)
        #expect(!model.settingsStore.settings.expiryEnabled)
        #expect(model.items.count == 5)
    }

    @Test func aChangeThatDeletesNothingAppliesWithoutAsking() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.requestExpiryChange(enabled: true, days: 7)

        #expect(model.pendingExpiryChange == nil)
        #expect(model.settingsStore.settings.expiryEnabled)
    }

    @Test func outOfRangeDaysAreClampedBeforeSaving() throws {
        let (model, dir) = try makeModel()
        defer { try? FileManager.default.removeItem(at: dir) }

        model.requestExpiryChange(enabled: true, days: 9_999)
        #expect(model.settingsStore.settings.expiryDays == 365)
    }
}
