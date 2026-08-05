import AppKit
import SwiftUI

/// Owns the settings window directly instead of going through SwiftUI's `Settings`
/// scene.
///
/// The scene is only reachable through `SettingsLink` or the `showSettingsWindow:`
/// action. `SettingsLink` cannot carry the side effects this app needs — the panel is
/// a non-activating window, so the app has to be activated explicitly or settings
/// opens behind whatever the user was working in — and the action is not delivered at
/// all when it is sent from that panel, because nothing in the responder chain claims
/// it. An `NSWindow` this app creates works from anywhere, every time.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(content: some View) {
        // Activate first: a non-activating panel leaves the app in the background, and
        // an ordinary window ordered front from there appears behind the frontmost app.
        NSApp.activate()

        if let window {
            window.makeKeyAndOrderFront(nil)
            window.center()
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 470),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Stash Settings"
        window.contentView = NSHostingView(rootView: content)
        window.isReleasedWhenClosed = false   // reuse it; SwiftUI state survives a close
        window.center()
        window.makeKeyAndOrderFront(nil)

        self.window = window
    }
}
