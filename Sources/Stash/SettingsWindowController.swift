import AppKit
import StashCore
import SwiftUI

/// The settings window, built on `NSTabViewController` in `.toolbar` style.
///
/// SwiftUI's `Settings` scene gives exactly this chrome — toolbar icons across the
/// top, the title following the selected pane — but it can only be opened by
/// `SettingsLink` from inside a menu. Sending `showSettingsWindow:` from the panel
/// was verified to do nothing at all: no settings window ever appears in
/// `NSApp.windows`, because Stash is an `LSUIElement` app with no key window for the
/// action to travel through.
///
/// `NSTabViewController` is the AppKit component the Settings scene is built on, so
/// driving it directly keeps the native look while working from anywhere.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(model: AppModel) {
        // A background accessory app needs the emphatic form; plain `activate()`
        // leaves the window ordered out behind the frontmost app.
        NSApp.activate(ignoringOtherApps: true)

        if let window {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            return
        }

        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar

        tabs.addTabViewItem(Self.tab("General", "gearshape", GeneralSettings(model: model)))
        tabs.addTabViewItem(Self.tab("Shortcut", "command", ShortcutSettings(model: model)))
        tabs.addTabViewItem(Self.tab("Privacy", "hand.raised", PrivacySettings(model: model)))
        tabs.addTabViewItem(Self.tab("About", "info.circle", AboutPane(model: model)))

        let window = NSWindow(contentViewController: tabs)
        // The controller retitles the window on every tab change, so seed it with the
        // pane that is actually selected — otherwise the first frame shows a static
        // title that nothing ever restores.
        tabs.selectedTabViewItemIndex = 0
        window.title = tabs.tabViewItems.first?.label ?? "Settings"
        window.styleMask.insert(.closable)
        window.toolbarStyle = .preference
        // Reused rather than recreated, so the panes keep their SwiftUI state and the
        // window reopens where the user left it.
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        self.window = window
    }

    private static func tab(_ title: String, _ symbol: String, _ content: some View) -> NSTabViewItem {
        let hosting = NSHostingController(rootView: SettingsPane { content })
        hosting.preferredContentSize = NSSize(width: 520, height: 470)
        // `NSTabViewController` retitles the window from the selected child view
        // controller. Without this it reads "Untitled", and it overwrites whatever
        // `window.title` was set to. Naming the pane is also what System Settings and
        // Safari do — the title tracks the tab.
        hosting.title = title

        let item = NSTabViewItem(viewController: hosting)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
}

/// Wraps every pane so the build stamp sits in the same corner on all of them.
struct SettingsPane<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: 520, height: 470)
            .overlay(alignment: .bottomTrailing) {
                Text(AppVersion.short)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.trailing, 10)
                    .padding(.bottom, 6)
                    .allowsHitTesting(false)
            }
    }
}
