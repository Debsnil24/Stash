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

@MainActor
@Test func settingsFileFromAnOlderBuildStillLoads() throws {
    // Swift's synthesised Decodable throws on a missing key even when the property
    // has a default, so adding a field silently reset every setting — including a
    // customised hotkey and the exclude list — on the next launch.
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "settings.json")

    let legacy = """
    {
      "excludedBundleIDs": ["com.1password.1password"],
      "hasShownAccessibilityExplainer": true,
      "hotkeyKeyCode": 35,
      "hotkeyModifiers": 2304
    }
    """
    try Data(legacy.utf8).write(to: url)

    let store = SettingsStore(url: url)

    // Values the old file had are preserved…
    #expect(store.settings.hotkeyKeyCode == 35)
    #expect(store.settings.hotkeyModifiers == 2304)
    #expect(store.settings.excludedBundleIDs == ["com.1password.1password"])
    // …and fields it predates fall back to their defaults.
    #expect(store.settings.historyLimit == 500)
    #expect(store.settings.checkForUpdatesAutomatically)
}

@Test func historyLimitIsClampedToItsRange() {
    var settings = AppSettings()
    settings.historyLimit = 5
    #expect(settings.effectiveHistoryLimit == AppSettings.historyLimitRange.lowerBound)
    settings.historyLimit = 99_999
    #expect(settings.effectiveHistoryLimit == AppSettings.historyLimitRange.upperBound)
    settings.historyLimit = 700
    #expect(settings.effectiveHistoryLimit == 700)
}

@Test func expiryIsOffByDefault() {
    #expect(AppSettings.default.expiryEnabled == false)
    #expect(AppSettings.default.expiryDays == 14)
}

@Test func expiryDaysIsClampedToItsRange() {
    var settings = AppSettings()
    settings.expiryDays = 0
    #expect(settings.effectiveExpiryDays == AppSettings.expiryDaysRange.lowerBound)
    settings.expiryDays = 10_000
    #expect(settings.effectiveExpiryDays == AppSettings.expiryDaysRange.upperBound)
    settings.expiryDays = 21
    #expect(settings.effectiveExpiryDays == 21)
}

@MainActor
@Test func settingsFileFromBeforeExpiryExistedStillLoads() throws {
    // Same migration hazard as historyLimit: a settings file written before this
    // field existed must not crash the decoder or reset anything else.
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "settings.json")

    let legacy = """
    {
      "excludedBundleIDs": [],
      "hasShownAccessibilityExplainer": false,
      "hotkeyKeyCode": 9,
      "hotkeyModifiers": 768,
      "historyLimit": 750
    }
    """
    try Data(legacy.utf8).write(to: url)

    let store = SettingsStore(url: url)
    #expect(store.settings.historyLimit == 750)
    #expect(store.settings.expiryEnabled == false)
    #expect(store.settings.expiryDays == 14)
}

@MainActor
@Test func settingsStoreNotifiesObserversWhenSettingsChange() throws {
    // Regression test for bug 1: SettingsStore must be @Observable so SwiftUI
    // views re-render when settings change. Without @Observable, preset buttons
    // updated the stored value but the Stepper display never refreshed.
    let dir = try Fixtures.temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SettingsStore(url: dir.appending(path: "settings.json"))

    // Access tracking: read the property inside withObservationTracking, then
    // mutate it. If @Observable is working, the onChange closure fires.
    // We use a nonisolatedbox to avoid Sendable/MainActor issues in the
    // @Sendable onChange closure.
    final class Box: @unchecked Sendable {
        var fired = false
    }
    let box = Box()

    withObservationTracking {
        _ = store.currentSettings.expiryDays
    } onChange: {
        box.fired = true
    }

    #expect(box.fired == false)

    var updated = store.currentSettings
    updated.expiryDays = 7
    store.currentSettings = updated

    #expect(box.fired == true)
    #expect(store.currentSettings.expiryDays == 7)
}
