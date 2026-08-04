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
        selectedIndex = items.isEmpty ? 0 : min(selectedIndex, items.count - 1)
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
}
