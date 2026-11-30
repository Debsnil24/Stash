import AppKit
import StashCore
import SwiftUI

/// Exists for one reason: `applicationWillTerminate`. SwiftUI's `App` has no
/// equivalent hook, and "clear history when Stash quits" has to run there.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// `@NSApplicationDelegateAdaptor` constructs the delegate itself, so there is no
    /// initialiser to hand the model to. `StashApp.init` publishes it here instead.
    static var model: AppModel?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Self.model?.handleTermination() }
    }
}

@main
struct StashApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel?
    @State private var launchError: String?

    var body: some Scene {
        MenuBarExtra("Stash", systemImage: "doc.on.clipboard") {
            if let model {
                Button("Open Stash \(model.currentShortcut.displayString)") {
                    model.togglePanel()
                }
                Text("\(model.totalCount) items")
                Divider()
                Button("Settings…") { model.openSettings() }
                    .keyboardShortcut(",")
            } else if let launchError {
                Text(launchError)
            }
            Divider()
            Button("Quit Stash") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .menuBarExtraStyle(.menu)

        // No SwiftUI `Settings` scene: it can only be opened by `SettingsLink` from a
        // menu, which the panel's gear button cannot use. `SettingsWindowController`
        // reproduces the same chrome and works from anywhere.
    }

    init() {
        do {
            let model = try AppModel.live()
            model.startMonitoring()
            model.panel.setContent(PanelView(model: model))
            AppDelegate.model = model
            if E2E.isEnabled {
                // No global hotkey (it would take the user's shortcut) and no network.
                E2E.install(model: model)
            } else {
                model.registerHotkey()
                model.checkForUpdatesIfEnabled()
            }
            _model = State(initialValue: model)
        } catch {
            _launchError = State(initialValue: "Stash could not start: \(error.localizedDescription)")
        }
    }
}
