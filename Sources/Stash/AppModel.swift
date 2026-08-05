import AppKit
import Foundation
import Observation
import os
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
    /// Chip counts. Computed once per refresh from the unfiltered history, so the
    /// chip row does not re-scan the store per chip per render.
    private(set) var kindCounts: [ItemKind: Int] = [:]
    private(set) var totalCount = 0
    var statusMessage: String?

    init(store: Store, monitor: ClipboardMonitor, settingsStore: SettingsStore) {
        self.store = store
        self.monitor = monitor
        self.settingsStore = settingsStore
        monitor.filter = PrivacyFilter(excludedBundleIDs: Set(settingsStore.settings.excludedBundleIDs))
        store.itemCapOverride = settingsStore.settings.effectiveHistoryLimit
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
            let all = try store.allItems()
            totalCount = all.count
            kindCounts = Dictionary(grouping: all, by: \.kind).mapValues(\.count)
            items = Store.filter(all, matching: searchText, kind: kindFilter)
        } catch {
            items = []
            kindCounts = [:]
            totalCount = 0
            statusMessage = "Could not read history: \(error.localizedDescription)"
        }
        selectedIndex = items.isEmpty ? 0 : min(selectedIndex, items.count - 1)
    }

    /// `nil` means the All chip.
    func count(of kind: ItemKind?) -> Int {
        guard let kind else { return totalCount }
        return kindCounts[kind] ?? 0
    }

    /// Escape backs out one level at a time: clear the search, then drop the category
    /// filter, then close. Closing on the first press threw away typing too eagerly.
    func escape() {
        if !searchText.isEmpty {
            searchText = ""
        } else if kindFilter != nil {
            kindFilter = nil
        } else {
            panel.hide(restoringFocus: true)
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
            if let filename = item.imageFilename {
                ThumbnailCache.shared.invalidate(filename: filename)
            }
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

    // MARK: - Settings

    /// Every settings write goes through here so the change is persisted *and* pushed
    /// into whichever live object enforces it. Storing a value without applying it was
    /// the easy bug to write.
    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        var settings = settingsStore.settings
        mutate(&settings)
        settingsStore.settings = settings
        applyLiveSettings()
    }

    private func applyLiveSettings() {
        let settings = settingsStore.settings
        monitor.filter = PrivacyFilter(excludedBundleIDs: Set(settings.excludedBundleIDs))
        store.itemCapOverride = settings.effectiveHistoryLimit
        do {
            try store.enforceItemCap()
            refresh()
        } catch {
            statusMessage = "Could not apply the history limit: \(error.localizedDescription)"
        }
    }

    /// Read straight from `SMAppService` rather than from `AppSettings` — the user can
    /// also change it in System Settings, and a stored copy would drift.
    var opensAtLogin: Bool {
        LoginItem.isEnabled
    }

    var canOpenAtLogin: Bool {
        LoginItem.availability == .available
    }

    func setOpensAtLogin(_ enabled: Bool) {
        let applied = LoginItem.setEnabled(enabled)
        if applied != enabled {
            statusMessage = enabled
                ? "macOS blocked the login item. Enable Stash in System Settings › General › Login Items."
                : "macOS did not remove the login item. Check System Settings › General › Login Items."
        }
    }

    @ObservationIgnored private let settingsWindow = SettingsWindowController()

    /// The one route into settings. The menu bar item and the panel's gear button
    /// both call this, so there is only ever one settings window.
    func openSettings() {
        panel.hide(restoringFocus: false)
        settingsWindow.show(model: self)
    }

    let updateChecker = UpdateChecker()

    /// Fired once at launch when the setting allows it. A failure here is silent —
    /// a background check that cannot reach GitHub is not worth a dialog.
    func checkForUpdatesIfEnabled() {
        guard settingsStore.settings.checkForUpdatesAutomatically else { return }
        Task { await updateChecker.check() }
    }

    /// Run from `applicationWillTerminate`, so the opt-in actually takes effect.
    func handleTermination() {
        guard settingsStore.settings.clearHistoryOnQuit else { return }
        try? store.deleteAll()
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
        pasteCoordinator.pasteAsPlainText = settingsStore.settings.pasteAsPlainText
        let outcome = pasteCoordinator.paste(item, imageStore: store.imageStore)
        refresh()

        guard outcome == .copiedOnly else {
            statusMessage = nil
            return
        }

        // Always say something. The explainer below is deliberately once-only, but it
        // used to be the *only* feedback: after the first time, a paste that could not
        // reach Accessibility just quietly copied and looked like nothing happened.
        statusMessage = "Accessibility is off, so the item was only copied — press ⌘V to paste it."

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

    func pasteRow(at index: Int) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
        paste(items[index])
    }

    func deleteSelected() {
        guard let item = selectedItem else { return }
        delete(item)
    }
}
