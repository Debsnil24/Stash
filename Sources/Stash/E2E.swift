import AppKit
import Foundation
import StashCore

/// Hooks for `scripts/e2e.sh` and `scripts/load.sh`. Off unless `STASH_E2E=1` *and*
/// `STASH_SUPPORT_DIR` are both set, so the test mode can never run against the
/// user's real history.
///
/// Commands arrive as a distributed notification whose object is
/// `"<nonce> <command> [argument]"`. After each one the app writes
/// `$STASH_SUPPORT_DIR/e2e-state.json`, echoing the nonce so the script knows the
/// snapshot answers its command.
@MainActor
enum E2E {
    static let isEnabled = ProcessInfo.processInfo.environment["STASH_E2E"] == "1"
        && ProcessInfo.processInfo.environment["STASH_SUPPORT_DIR"] != nil

    static let commandNotification = Notification.Name("com.debsnil.stash.e2e.command")

    private static var lastOpenMs: Double?
    private static var observer: Observer?

    /// The selector-based API is the only one that takes a suspension behaviour.
    @MainActor private final class Observer: NSObject {
        let model: AppModel
        let stateURL: URL
        init(model: AppModel, stateURL: URL) {
            self.model = model
            self.stateURL = stateURL
        }

        @objc func received(_ note: Notification) {
            let message = note.object as? String ?? ""
            E2E.handle(message, model: model, stateURL: stateURL)
        }
    }

    static func install(model: AppModel) {
        guard isEnabled, let dir = ProcessInfo.processInfo.environment["STASH_SUPPORT_DIR"] else { return }
        let stateURL = URL(fileURLWithPath: dir).appending(path: "e2e-state.json")
        let observer = Observer(model: model, stateURL: stateURL)
        Self.observer = observer
        // `.deliverImmediately`: AppKit otherwise holds distributed notifications
        // while the app is inactive, which a menu-bar app nearly always is.
        DistributedNotificationCenter.default().addObserver(
            observer, selector: #selector(Observer.received(_:)),
            name: commandNotification, object: nil, suspensionBehavior: .deliverImmediately
        )
        write(nonce: "launch", model: model, refreshMs: 0, to: stateURL)
    }

    private static func handle(_ message: String, model: AppModel, stateURL: URL) {
        let parts = message.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return }
        let argument = parts.count > 2 ? parts[2] : ""
        let index = Int(argument) ?? -1

        switch parts[1] {
        case "toggle-panel":
            let start = ContinuousClock.now
            model.togglePanel()
            lastOpenMs = milliseconds(since: start)
        // The same methods the panel's key monitor and gestures call.
        case "search": model.searchText = argument
        case "select": model.selectOnly(at: index)
        case "toggle": model.toggleSelection(at: index)   // ⌘-click
        case "pin": if model.items.indices.contains(index) { model.togglePin(model.items[index]) }
        case "paste-selected": model.pasteSelected()      // ↩
        case "delete-selected": model.deleteSelected()    // ⌘⌫
        default: break                                    // "dump"
        }

        let start = ContinuousClock.now
        model.refresh()
        write(nonce: parts[0], model: model, refreshMs: milliseconds(since: start), to: stateURL)
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
    }

    private static func write(nonce: String, model: AppModel, refreshMs: Double, to url: URL) {
        let selected = Set(model.selectedItems.map(\.persistentModelID))
        let state: [String: Any] = [
            "nonce": nonce,
            "panelVisible": model.panel.isVisible,
            "searchText": model.searchText,
            "totalCount": model.totalCount,
            "itemCount": model.items.count,
            "selectedIndex": model.selectedIndex,
            "refreshMs": refreshMs,
            "openMs": lastOpenMs ?? -1,
            // Capped so a 20,000-item history does not write megabytes per command.
            "items": model.items.prefix(500).map { item in
                [
                    "kind": item.kind.rawValue,
                    "text": item.text ?? "",
                    "pinned": item.isPinned,
                    "selected": selected.contains(item.persistentModelID),
                ] as [String: Any]
            },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: state) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
