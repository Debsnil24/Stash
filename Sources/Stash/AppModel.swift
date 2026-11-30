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
        applyLiveSettings()
        // A status message is cleared once the panel that showed it closes, so it
        // never greets the next opening stale. Cleared on close rather than on open:
        // the launch-recovery notice and background save errors are set while the
        // panel is hidden and must survive until it has been seen once.
        panel.onHide = { [weak self] in self?.statusMessage = nil }
    }

    static func live() throws -> AppModel {
        // Test isolation: the e2e and load scripts point this at a throwaway folder.
        let support = try ProcessInfo.processInfo.environment["STASH_SUPPORT_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? StashPaths.supportDirectory(base: StashPaths.defaultBaseDirectory())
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

    /// The store revision `kindCounts` was computed at, so a search keystroke does not
    /// recount 20,000 rows that have not changed.
    @ObservationIgnored private var countedRevision: Int?

    func refresh() {
        do {
            let all = try store.allItems()
            if countedRevision != store.revision {
                totalCount = all.count
                kindCounts = all.reduce(into: [:]) { $0[$1.kind, default: 0] += 1 }
                countedRevision = store.revision
            }
            items = Store.filter(all, matching: searchText, kind: kindFilter)
        } catch {
            items = []
            kindCounts = [:]
            totalCount = 0
            countedRevision = nil
            statusMessage = "Could not read history: \(error.localizedDescription)"
        }
        selectedIndex = items.isEmpty ? 0 : min(selectedIndex, items.count - 1)
        // Drop anything the filter, the search or an eviction removed, so the
        // selection can never include a row the user cannot see.
        if !selectedIDs.isEmpty {
            selectedIDs.formIntersection(items.map(\.persistentModelID))
        }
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

    /// Applies an expiry change, or parks it in `pendingExpiryChange` for the
    /// confirmation dialog when it would delete items (see `AppSettings.expiryChange`).
    func requestExpiryChange(enabled: Bool, days: Int) {
        let current = settingsStore.settings
        var proposed = current
        proposed.expiryEnabled = enabled
        proposed.expiryDays = days
        let clampedDays = proposed.effectiveExpiryDays

        let change = current.expiryChange(to: proposed) { interval in
            (try? store.countExpirable(threshold: interval, now: Date())) ?? 0
        }
        switch change {
        case .apply:
            updateSettings {
                $0.expiryEnabled = enabled
                $0.expiryDays = clampedDays
            }
        case .confirm(let count):
            pendingExpiryChange = PendingExpiryChange(enabled: enabled, days: clampedDays, deleteCount: count)
        }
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
        store.itemCap = settings.effectiveHistoryLimit
        store.expiryInterval = settings.expiryInterval
        do {
            try store.enforceItemCap()
            try store.enforceExpiry(now: Date())
        } catch {
            statusMessage = "Could not apply the history limit: \(error.localizedDescription)"
        }
        // Outside the `do`, so the list still loads at launch if enforcement fails.
        refresh()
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
        updateSettings {
            $0.hotkeyKeyCode = shortcut.keyCode
            $0.hotkeyModifiers = shortcut.modifiers
        }
        registerHotkey()
    }

    func togglePanel() {
        if panel.isVisible {
            panel.hide(restoringFocus: true)
        } else {
            searchText = ""
            kindFilter = nil
            resetSelection()
            refresh()
            panel.show()
        }
    }

    // `@ObservationIgnored` is required: the macro cannot rewrite a `lazy` stored property.
    @ObservationIgnored private(set) lazy var pasteCoordinator = PasteCoordinator(monitor: monitor, panel: panel)

    /// Set once when Accessibility is denied and the explainer has not been shown yet.
    var accessibilityExplainer: String?

    func paste(_ item: ClipboardItem) {
        let outcome = pasteCoordinator.paste(
            item,
            imageStore: store.imageStore,
            asPlainText: settingsStore.settings.pasteAsPlainText
        )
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

        // The HUD, not `statusMessage`: the panel is already closed by now.
        PasteHUD.show("Accessibility is off, so the item was only copied — press ⌘V to paste it.")

        // No system prompt or explainer alert in a test run: nobody is there to answer.
        guard !E2E.isEnabled else { return }
        Paster.promptForTrust()
        guard !settingsStore.settings.hasShownAccessibilityExplainer else { return }

        accessibilityExplainer = """
        Stash copied the item to your clipboard — press ⌘V to paste it.

        To have Stash paste for you automatically, grant Accessibility permission in \
        System Settings › Privacy & Security › Accessibility.
        """
        updateSettings { $0.hasShownAccessibilityExplainer = true }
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
        // Read on every render: skip the pass over every row when nothing is selected.
        let selected = selectedIDs.isEmpty ? [] : items.filter { selectedIDs.contains($0.persistentModelID) }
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

    /// Back to the top row, nothing else selected. For a new list (search, filter,
    /// reopening), where the old row index points at some unrelated item. Not done
    /// in `refresh()`, which also runs after pin, delete and paste and must keep the
    /// cursor where it was.
    func resetSelection() {
        selectedIndex = 0
        selectedIDs = []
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

        let result = pasteCoordinator.paste(items, imageStore: store.imageStore)
        selectedIDs = []
        refresh()

        switch result {
        case .nothingToCombine(let imageCount):
            statusMessage = imageCount == 1
                ? "An image cannot be combined with anything — paste it on its own."
                : "Images cannot be combined into one paste — select them one at a time."
        case .pasted(let outcome, let skippedImages):
            if skippedImages > 0 {
                PasteHUD.show(skippedImages == 1
                    ? "Pasted as one block. One image was left out — images cannot be joined with text."
                    : "Pasted as one block. \(skippedImages) images were left out — images cannot be joined with text.")
            }
            // After the skipped-images note, so "press ⌘V" wins when both apply: it
            // is the one the user has to act on.
            reportAccessibility(outcome)
        }
    }

    func pasteRow(at index: Int) {
        guard items.indices.contains(index) else { return }
        selectOnly(at: index)
        paste(items[index])
    }

    /// ⌘⌫ deletes everything selected, not just the cursor row. A multi-delete
    /// skips pinned rows: there is no undo, and a pin is an explicit "keep this".
    /// Deleting a single pinned row, which the user pointed at directly, still works.
    func deleteSelected() {
        let selection = selectedItems
        guard selection.count > 1 else {
            selection.first.map(delete)
            return
        }
        let doomed = selection.filter { !$0.isPinned }
        selectedIDs = []
        doomed.forEach(delete)

        let kept = selection.count - doomed.count
        if kept > 0 {
            statusMessage = "\(doomed.count) deleted, \(kept) pinned kept. Unpin an item to delete it."
        }
    }
}
