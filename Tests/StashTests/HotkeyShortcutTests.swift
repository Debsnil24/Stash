import AppKit
import Carbon.HIToolbox
import Testing
@testable import Stash

@Suite struct HotkeyShortcutTests {
    private let keyV = UInt16(kVK_ANSI_V)

    @Test func shiftAloneIsRejected() {
        #expect(HotkeyShortcut(keyCode: keyV, flags: [.shift]) == nil)
    }

    @Test func noModifierIsRejected() {
        #expect(HotkeyShortcut(keyCode: keyV, flags: []) == nil)
    }

    @Test func commandShiftMapsToCarbonMask() {
        #expect(HotkeyShortcut(keyCode: keyV, flags: [.command, .shift]) == .commandShiftV)
    }

    @Test func optionCommandMapsToCarbonMask() {
        #expect(HotkeyShortcut(keyCode: keyV, flags: [.command, .option]) == .optionCommandV)
    }

    @Test func controlAloneIsEnough() {
        let shortcut = HotkeyShortcut(keyCode: keyV, flags: [.control])
        #expect(shortcut?.modifiers == UInt32(controlKey))
    }

    @Test func systemShortcutsAreReportedByName() {
        let spotlight = HotkeyShortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))
        #expect(HotkeyShortcut.systemOwner(of: spotlight) == "Spotlight")
        #expect(HotkeyShortcut.systemOwner(of: .optionCommandV) == nil)
    }
}
