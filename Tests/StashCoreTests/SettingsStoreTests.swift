import Foundation
import Testing
@testable import StashCore

@MainActor
@Test func defaultsAreCommandShiftV() {
    #expect(AppSettings.default.hotkeyKeyCode == 9)      // kVK_ANSI_V
    #expect(AppSettings.default.hotkeyModifiers == 768)  // cmdKey | shiftKey
    #expect(AppSettings.default.excludedBundleIDs.isEmpty)
    #expect(AppSettings.default.hasShownAccessibilityExplainer == false)
}

@MainActor
@Test func missingFileYieldsDefaults() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let store = SettingsStore(url: dir.appending(path: "settings.json"))
    #expect(store.currentSettings == AppSettings.default)
}

@MainActor
@Test func settingsRoundTripThroughDisk() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "settings.json")

    let writer = SettingsStore(url: url)
    var updated = AppSettings.default
    updated.hotkeyModifiers = 2304                  // cmdKey | optionKey
    updated.excludedBundleIDs = ["com.1password.1password"]
    writer.settings = updated

    let reader = SettingsStore(url: url)
    #expect(reader.settings == updated)
}

@MainActor
@Test func corruptSettingsFileFallsBackToDefaults() throws {
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "settings.json")
    try Data("this is not json".utf8).write(to: url)

    #expect(SettingsStore(url: url).settings == AppSettings.default)
}
