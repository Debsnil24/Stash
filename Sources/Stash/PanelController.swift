import AppKit
import Carbon.HIToolbox
import SwiftUI

/// SwiftUI cannot create a window that takes key focus without activating the app.
/// `.nonactivatingPanel` can: the panel becomes key (so typing and arrow keys reach it)
/// while the previously frontmost application stays put and can be re-activated on hide.
/// This is the only place AppKit window complexity lives.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private(set) var previousApplication: NSRunningApplication?
    private let panel: NSPanel

    var isVisible: Bool { panel.isVisible }

    /// A local event monitor that intercepts keyDown events before the TextField consumes
    /// them. This is the primary keyboard-navigation path (see Task 12); `.onKeyPress` on
    /// a SwiftUI View does not fire when a focused TextField is eating arrow/return/escape.
    private var keyMonitor: Any?
    /// Right-clicks are watched here rather than in the view, because SwiftUI
    /// evaluates `.contextMenu` content during ordinary layout — not only when the
    /// menu opens. Moving the selection from inside that closure mutated state on
    /// every layout pass, which invalidated the view and relaid it out, forever.
    private var rightClickMonitor: Any?

    func installKeyMonitor(onDown: @escaping @MainActor (_ extending: Bool) -> Void,
                           onUp: @escaping @MainActor (_ extending: Bool) -> Void,
                           onReturn: @escaping @MainActor () -> Void,
                           onEscape: @escaping @MainActor () -> Void,
                           onDelete: @escaping @MainActor () -> Void = {},
                           onNumber: @escaping @MainActor (Int) -> Void = { _ in },
                           onSettings: @escaping @MainActor () -> Void = {},
                           onRightClick: @escaping @MainActor () -> Void = {}) {
        guard keyMonitor == nil else { return }

        // Returns the event so normal dispatch continues and the context menu still
        // opens — the selection is simply already correct by the time it is built.
        // Local monitors see events for every window in the app, Settings included,
        // so both handlers act only on events addressed to the panel. Without this,
        // Return, arrows and ⌘⌫ in the Settings window drove the hidden panel.
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window === self.panel else { return }
                onRightClick()
            }
            return event
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, MainActor.assumeIsolated({ event.window === self.panel }) else { return event }

            // ⌘, matches the standard Settings shortcut. The panel is non-activating,
            // so the app menu's own ⌘, never reaches it.
            if event.modifierFlags.contains(.command), Int(event.keyCode) == kVK_ANSI_Comma {
                onSettings()
                return nil
            }

            // ⌘1–⌘9 pastes the nth row without leaving the search field.
            if event.modifierFlags.contains(.command),
               let digit = Self.digit(for: Int(event.keyCode))
            {
                onNumber(digit)
                return nil
            }
            // ⌘⌫ deletes the selection. Plain ⌫ has to keep editing the search field.
            if event.modifierFlags.contains(.command), Int(event.keyCode) == kVK_Delete {
                onDelete()
                return nil
            }

            // ⇧ with an arrow extends the selection instead of moving it, the way
            // every macOS list behaves.
            let extending = event.modifierFlags.contains(.shift)

            switch Int(event.keyCode) {
            case kVK_DownArrow: onDown(extending); return nil
            case kVK_UpArrow: onUp(extending); return nil
            case kVK_Return: onReturn(); return nil
            case kVK_Escape: onEscape(); return nil
            default: return event
            }
        }
    }

    private static func digit(for keyCode: Int) -> Int? {
        switch keyCode {
        case kVK_ANSI_1: 1
        case kVK_ANSI_2: 2
        case kVK_ANSI_3: 3
        case kVK_ANSI_4: 4
        case kVK_ANSI_5: 5
        case kVK_ANSI_6: 6
        case kVK_ANSI_7: 7
        case kVK_ANSI_8: 8
        case kVK_ANSI_9: 9
        default: nil
        }
    }

    func uninstallKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let monitor = rightClickMonitor {
            NSEvent.removeMonitor(monitor)
            rightClickMonitor = nil
        }
    }

    override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.title = "Stash"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        // `.titled` is required for the panel to take key focus, but it also brings the
        // traffic lights, which sat on top of the search field next to the app's own
        // close button. Hiding them leaves the focus behaviour and drops the chrome.
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.minSize = NSSize(width: 640, height: 380)
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
    }

    func setContent(_ view: some View) {
        let hosting = NSHostingView(rootView: view)
        // `.fullSizeContentView` lets the content *draw* under the hidden titlebar, but
        // SwiftUI still reserves a ~28 pt top safe-area inset for it, which left an empty
        // band above the search field. The panel has no titlebar to avoid.
        hosting.safeAreaRegions = []
        panel.contentView = hosting
    }

    func show() {
        // Record who had focus BEFORE the panel appears — this is what paste restores to.
        previousApplication = NSWorkspace.shared.frontmostApplication
        centerOnActiveScreen()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Called when a visible panel closes, by any route.
    var onHide: (@MainActor () -> Void)?

    func hide(restoringFocus: Bool) {
        if panel.isVisible { onHide?() }
        panel.orderOut(nil)
        if restoringFocus {
            previousApplication?.activate()
        }
    }

    /// Losing key status (clicking elsewhere, Escape via the view) closes the panel.
    func windowDidResignKey(_ notification: Notification) {
        guard panel.isVisible else { return }
        hide(restoringFocus: false)
    }

    private func centerOnActiveScreen() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + visible.height * 0.1
        ))
    }
}
