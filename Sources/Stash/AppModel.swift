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
