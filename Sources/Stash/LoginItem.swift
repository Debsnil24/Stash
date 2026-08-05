import Foundation
import os
import ServiceManagement

/// Open-at-login, via `SMAppService`.
///
/// The state is owned by the system, not by `AppSettings` — the user can also turn it
/// off in System Settings › General › Login Items, and a stored copy would drift out
/// of sync with that. So this always reads back from `SMAppService`.
///
/// Registration only works from a real `.app` bundle. Running the bare SPM executable
/// (`swift run Stash`) reports `.notFound` and toggling is a no-op, which is why the
/// settings row explains itself rather than silently failing.
@MainActor
enum LoginItem {
    private static let log = Logger(subsystem: "com.debsnil.stash", category: "loginitem")

    enum Availability {
        case available
        /// Not running from an .app bundle, so the system has nothing to register.
        case unavailable
    }

    static var availability: Availability {
        Bundle.main.bundleURL.pathExtension == "app" ? .available : .unavailable
    }

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns the state actually in effect afterwards, which is not always the state
    /// that was asked for — the user can have the login item blocked system-wide.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        guard availability == .available else { return false }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            log.error("Could not \(enabled ? "register" : "unregister") the login item: \(error.localizedDescription)")
        }
        return isEnabled
    }

    /// Opens the Login Items pane, for the case where the system has the item blocked
    /// and only the user can unblock it.
    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
