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

    func installKeyMonitor(onDown: @escaping @MainActor () -> Void,
                           onUp: @escaping @MainActor () -> Void,
                           onReturn: @escaping @MainActor () -> Void,
                           onEscape: @escaping @MainActor () -> Void) {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard self != nil else { return event }
            switch Int(event.keyCode) {
            case kVK_DownArrow: onDown(); return nil
            case kVK_UpArrow: onUp(); return nil
            case kVK_Return: onReturn(); return nil
            case kVK_Escape: onEscape(); return nil
            default: return event
            }
        }
    }

    func uninstallKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    override init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.title = "Stash"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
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
        panel.contentView = NSHostingView(rootView: view)
    }

    func toggle() {
        if panel.isVisible {
            hide(restoringFocus: true)
        } else {
            show()
        }
    }

    func show() {
        // Record who had focus BEFORE the panel appears — this is what paste restores to.
        previousApplication = NSWorkspace.shared.frontmostApplication
        centerOnActiveScreen()
        panel.makeKeyAndOrderFront(nil)
    }

    func hide(restoringFocus: Bool) {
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
