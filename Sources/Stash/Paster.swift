import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Accessibility is required *only* for this: synthesising the ⌘V keystroke after the
/// user picks an item. Monitoring, the hotkey and storage all work without it.
enum Paster {
    static let accessibilityPromptKey = "AXTrustedCheckOptionPrompt"

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system prompt. macOS only shows it once per app signature.
    static func promptForTrust() {
        let options = [accessibilityPromptKey as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    static func synthesizeCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyCode = CGKeyCode(kVK_ANSI_V)

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        keyUp?.flags = .maskCommand

        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}
