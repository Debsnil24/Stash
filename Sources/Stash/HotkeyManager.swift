import AppKit
import Carbon.HIToolbox
import Foundation

/// Carbon `RegisterEventHotKey` is still the only reliable global hotkey API on macOS
/// and needs no special permission. ⌘V is never registered here — the app only ever
/// *synthesises* ⌘V, it does not intercept it.
struct HotkeyShortcut: Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let commandShiftV = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_V),
                                              modifiers: UInt32(cmdKey | shiftKey))
    /// Recommended alternative: collides with nothing standard.
    static let optionCommandV = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_V),
                                               modifiers: UInt32(cmdKey | optionKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// A recorded keystroke, or nil when it has no ⌘, ⌥ or ⌃. ⇧ alone is not
    /// enough: a global ⇧V would swallow every capital V typed anywhere.
    init?(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        guard !flags.intersection([.command, .option, .control]).isEmpty else { return nil }
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        self.init(keyCode: UInt32(keyCode), modifiers: modifiers)
    }

    var displayString: String {
        var parts = ""
        if modifiers & UInt32(controlKey) != 0 { parts += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { parts += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { parts += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { parts += "⌘" }
        return parts + Self.keyName(for: keyCode)
    }

    /// Combinations macOS owns. `RegisterEventHotKey` succeeds on these without ever
    /// delivering the event, so they must be rejected by name rather than by status code.
    static func systemOwner(of shortcut: HotkeyShortcut) -> String? {
        let command = UInt32(cmdKey)
        let shift = UInt32(shiftKey)
        let known: [(UInt32, UInt32, String)] = [
            (UInt32(kVK_Space), command, "Spotlight"),
            (UInt32(kVK_Space), command | shift, "the input source switcher"),
            (UInt32(kVK_Tab), command, "the application switcher"),
            (UInt32(kVK_ANSI_3), command | shift, "screenshots"),
            (UInt32(kVK_ANSI_4), command | shift, "screenshots"),
            (UInt32(kVK_ANSI_5), command | shift, "screenshots"),
            (UInt32(kVK_ANSI_Q), command, "Quit"),
        ]
        return known.first { $0.0 == shortcut.keyCode && $0.1 == shortcut.modifiers }?.2
    }

    static func keyName(for keyCode: UInt32) -> String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "?"
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { buffer -> OSStatus in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return -1
            }
            return UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState, characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return "?" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

@MainActor
final class HotkeyManager {
    enum RegistrationError: Error, LocalizedError {
        case registrationFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .registrationFailed(let status):
                "The shortcut is already taken by another application or the system (error \(status))."
            }
        }
    }

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var handler: (@MainActor () -> Void)?

    /// Carbon needs a C function pointer, which cannot capture. This holds the one
    /// live manager so the callback can find it. Guarded with a nil check inside the
    /// callback to handle the narrow race between unregister() clearing the reference
    /// and a pending event firing on the run loop.
    private static var active: HotkeyManager?

    func register(_ shortcut: HotkeyShortcut, handler: @escaping @MainActor () -> Void) throws {
        unregister()
        self.handler = handler
        Self.active = self

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                MainActor.assumeIsolated {
                    // Guard against the race where unregister() sets active = nil
                    // but a pending event fires before the handler is removed.
                    HotkeyManager.active?.handler?()
                }
                return noErr
            },
            1, &eventType, nil, &eventHandler
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x53545348), id: 1)   // 'STSH'
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard status == noErr else {
            unregister()
            throw RegistrationError.registrationFailed(status)
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }
}
