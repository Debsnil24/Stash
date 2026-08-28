import AppKit
import Foundation
import Observation
import os
import StashCore
import SwiftData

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
        store.expiryOverride = Self.expiryInterval(for: settingsStore.settings)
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

        // Age-based eviction only fires on new copies otherwise, so a sweep here
        // catches anything that went stale while Stash was not running.
        model.sweepExpiredItems()

        return model
    }

    func startMonitoring() {
        monitor.start()
        startExpirySweepTimer()
    }

    /// Count-based eviction (`enforceItemCap`) runs on every new copy, but age-based
    /// eviction needs to catch items going stale while the user is not actively
    /// copying anything. A daily timer is enough — expiry is measured in days, so
    /// missing the exact hour it crosses the threshold is not user-visible.
    private static let expirySweepInterval: TimeInterval = 24 * 60 * 60
    private var expirySweepTimer: Timer?

    private func startExpirySweepTimer() {
        guard expirySweepTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.expirySweepInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sweepExpiredItems()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        expirySweepTimer = timer
    }

    func sweepExpiredItems() {
        do {
            try store.enforceExpiry(now: Date())
            refresh()
        } catch {
            statusMessage = "Could not apply the expiry setting: \(error.localizedDescription)"
        }
    }

    /// `nil` when expiry is off, so `Store.enforceExpiry` skips straight past it.
    private static func expiryInterval(for settings: AppSettings) -> TimeInterval? {
        guard settings.expiryEnabled else { return nil }
        return TimeInterval(settings.effectiveExpiryDays) * 24 * 60 * 60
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
        // Drop anything the filter, the search or an eviction removed, so the
        // selection can never include a row the user cannot see.
        let visible = Set(items.map(\.persistentModelID))
        selectedIDs.formIntersection(visible)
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

    // MARK: - Expiry change with pre-deletion warning

    /// Holds the details of a pending expiry change that would delete items, so the
    /// confirmation dialog can show an accurate count and the view can commit or
    /// discard it.
    struct PendingExpiryChange: Equatable {
        let enabled: Bool
        let days: Int
        let deleteCount: Int
    }

    /// Non-nil when a confirmation dialog is waiting for the user's decision.
    var pendingExpiryChange: PendingExpiryChange?

    /// The effective expiry threshold in seconds, or nil when expiry is off.
    private static func expiryThreshold(for settings: AppSettings) -> TimeInterval? {
        guard settings.expiryEnabled else { return nil }
        return TimeInterval(settings.effectiveExpiryDays) * 24 * 60 * 60
    }

    /// Checks whether an expiry setting change would delete items, and if so, sets
    /// `pendingExpiryChange` so the UI can show a confirmation dialog. Returns true
    /// if the caller should wait for the dialog (i.e. the change has NOT been applied
    /// yet), false if the change was applied immediately (no items would be deleted).
    ///
    /// The warning appears only when the effective threshold is getting shorter or
    /// being turned on for the first time — lengthening or turning off never deletes
    /// anything, so no dialog is shown.
    @discardableResult
    func requestExpiryChange(enabled: Bool, days: Int) -> Bool {
        let current = settingsStore.settings
        let currentThreshold = Self.expiryThreshold(for: current)
        let clampedDays = min(max(days, AppSettings.expiryDaysRange.lowerBound),
                              AppSettings.expiryDaysRange.upperBound)
        let newThreshold = enabled ? TimeInterval(clampedDays) * 24 * 60 * 60 : nil

        // Only a shorter (or newly-enabled) threshold can delete items.
        guard let newThreshold else {
            // Turning expiry off — no deletion possible.
            updateSettings { $0.expiryEnabled = false }
            return false
        }

        let wouldShorten: Bool
        if let currentThreshold {
            wouldShorten = newThreshold < currentThreshold
        } else {
            // Expiry was off; turning it on with any history.
            wouldShorten = true
        }

        if wouldShorten {
            let count = (try? store.countExpirable(threshold: newThreshold, now: Date())) ?? 0
            if count > 0 {
                pendingExpiryChange = PendingExpiryChange(enabled: enabled, days: clampedDays,
                                                          deleteCount: count)
                return true
            }
        }

        // No items at risk — apply immediately.
        updateSettings {
            $0.expiryEnabled = enabled
            $0.expiryDays = clampedDays
        }
        return false
    }

    /// Called from the confirmation dialog's "Confirm" button.
    func confirmPendingExpiryChange() {
        guard let pending = pendingExpiryChange else { return }
        pendingExpiryChange = nil
        updateSettings {
            $0.expiryEnabled = pending.enabled
            $0.expiryDays = pending.days
        }
    }

    /// Called from the confirmation dialog's "Cancel" button. Discards the pending
    /// change without touching the settings.
    func cancelPendingExpiryChange() {
        pendingExpiryChange = nil
    }

    private func applyLiveSettings() {
        let settings = settingsStore.settings
        monitor.filter = PrivacyFilter(excludedBundleIDs: Set(settings.excludedBundleIDs))
        store.itemCapOverride = settings.effectiveHistoryLimit
        store.expiryOverride = Self.expiryInterval(for: settings)
        do {
            try store.enforceItemCap()
            try store.enforceExpiry(now: Date())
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

        reportAccessibility(outcome)
    }

    /// Always says something. The explainer below is deliberately once-only, but it
    /// used to be the *only* feedback: after the first time, a paste that could not
    /// reach Accessibility just quietly copied and looked like nothing happened.
    private func reportAccessibility(_ outcome: PasteCoordinator.PasteOutcome) {
        guard outcome == .copiedOnly else {
            statusMessage = nil
            return
        }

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

    /// The cursor: the row the keyboard acts on and the preview follows. Also the
    /// anchor a ⇧-click or ⇧-arrow extends from.
    var selectedIndex = 0

    /// Multi-selection, keyed by identity rather than by row index. `refresh()`
    /// rebuilds `items` on every clipboard change, so an index-based set would
    /// silently slide onto different rows whenever something was copied with the
    /// panel open. Empty means "just the cursor row".
    private(set) var selectedIDs: Set<PersistentIdentifier> = []

    var selectedItem: ClipboardItem? {
        items.indices.contains(selectedIndex) ? items[selectedIndex] : nil
    }

    /// Everything the next paste will act on, in list order. Only ever rows that are
    /// currently visible: pasting something scrolled out of view by a search would be
    /// a nasty surprise.
    var selectedItems: [ClipboardItem] {
        let selected = items.filter { selectedIDs.contains($0.persistentModelID) }
        return selected.isEmpty ? [selectedItem].compactMap { $0 } : selected
    }

    var selectionCount: Int {
        max(selectedItems.count, items.isEmpty ? 0 : 1)
    }

    func isSelected(_ item: ClipboardItem) -> Bool {
        selectedIDs.isEmpty
            ? item.persistentModelID == selectedItem?.persistentModelID
            : selectedIDs.contains(item.persistentModelID)
    }

    /// Plain click: this row alone becomes the selection and the anchor.
    func selectOnly(at index: Int) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
        selectedIDs = []
    }

    /// ⌘-click: add or remove one row without disturbing the rest.
    func toggleSelection(at index: Int) {
        guard items.indices.contains(index) else { return }
        var ids = selectedIDs.isEmpty ? Set([items[selectedIndex].persistentModelID]) : selectedIDs
        let id = items[index].persistentModelID

        if ids.contains(id), ids.count > 1 {
            ids.remove(id)
        } else {
            ids.insert(id)
            selectedIndex = index
        }
        selectedIDs = ids
    }

    /// Right-click. Selects the row unless it is already part of the selection, which
    /// is how every macOS list behaves: the menu acts on what you clicked, and the
    /// highlight has to agree with it. Right-clicking inside a multi-selection leaves
    /// that selection alone so the menu can act on all of it.
    func selectForContextMenu(at index: Int) {
        guard items.indices.contains(index) else { return }
        guard !isSelected(items[index]) else {
            selectedIndex = index
            return
        }
        selectOnly(at: index)
    }

    /// ⇧-click and ⇧-arrow: everything between the anchor and this row.
    func extendSelection(to index: Int) {
        guard items.indices.contains(index), items.indices.contains(selectedIndex) else { return }
        let range = min(selectedIndex, index)...max(selectedIndex, index)
        selectedIDs = Set(range.map { items[$0].persistentModelID })
        selectedIndex = index
    }

    func moveSelection(by delta: Int, extending: Bool = false) {
        guard !items.isEmpty else { return }
        let target = min(max(selectedIndex + delta, 0), items.count - 1)
        if extending {
            extendSelection(to: target)
        } else {
            selectOnly(at: target)
        }
    }

    /// ⏎. Pastes the whole selection as one block when more than one row is picked.
    func pasteSelected() {
        let items = selectedItems
        guard !items.isEmpty else { return }

        guard items.count > 1 else {
            paste(items[0])
            return
        }

        pasteCoordinator.pasteAsPlainText = settingsStore.settings.pasteAsPlainText
        let result = pasteCoordinator.paste(items, imageStore: store.imageStore)
        selectedIDs = []
        refresh()

        switch result {
        case .nothingToCombine(let imageCount):
            statusMessage = imageCount == 1
                ? "An image cannot be combined with anything — paste it on its own."
                : "Images cannot be combined into one paste — select them one at a time."
        case .pasted(let outcome, let skippedImages):
            reportAccessibility(outcome)
            if skippedImages > 0 {
                statusMessage = skippedImages == 1
                    ? "Pasted as one block. One image was left out — images cannot be joined with text."
                    : "Pasted as one block. \(skippedImages) images were left out — images cannot be joined with text."
            }
        }
    }

    func pasteRow(at index: Int) {
        guard items.indices.contains(index) else { return }
        selectOnly(at: index)
        paste(items[index])
    }

    /// ⌘⌫ deletes everything selected, not just the cursor row.
    func deleteSelected() {
        let doomed = selectedItems
        guard !doomed.isEmpty else { return }
        selectedIDs = []
        for item in doomed {
            delete(item)
        }
    }
}
