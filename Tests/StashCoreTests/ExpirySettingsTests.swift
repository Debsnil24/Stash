import Foundation
import Testing
@testable import StashCore

@Test func expiryIntervalIsNilWhenOffAndClampedDaysWhenOn() {
    var settings = AppSettings()
    settings.expiryDays = 7
    #expect(settings.expiryInterval == nil)

    settings.expiryEnabled = true
    #expect(settings.expiryInterval == TimeInterval(7 * 24 * 60 * 60))

    settings.expiryDays = 0
    #expect(settings.expiryInterval == TimeInterval(24 * 60 * 60))
}

private func expirySettings(enabled: Bool, days: Int) -> AppSettings {
    var settings = AppSettings()
    settings.expiryEnabled = enabled
    settings.expiryDays = days
    return settings
}

@Test func enablingExpiryAsksFirstWhenItWouldDeleteItems() {
    let change = expirySettings(enabled: false, days: 14)
        .expiryChange(to: expirySettings(enabled: true, days: 14)) { _ in 3 }
    #expect(change == .confirm(deleteCount: 3))
}

@Test func enablingExpiryAppliesWhenNothingIsOldEnough() {
    let change = expirySettings(enabled: false, days: 14)
        .expiryChange(to: expirySettings(enabled: true, days: 14)) { _ in 0 }
    #expect(change == .apply)
}

@Test func disablingExpiryAppliesWithoutCounting() {
    var counted = false
    let change = expirySettings(enabled: true, days: 7)
        .expiryChange(to: expirySettings(enabled: false, days: 7)) { _ in
            counted = true
            return 99
        }
    #expect(change == .apply)
    #expect(!counted)
}

@Test func shorteningExpiryAsksFirstUsingTheNewInterval() {
    var asked: TimeInterval?
    let change = expirySettings(enabled: true, days: 30)
        .expiryChange(to: expirySettings(enabled: true, days: 7)) { interval in
            asked = interval
            return 5
        }
    #expect(change == .confirm(deleteCount: 5))
    #expect(asked == TimeInterval(7 * 24 * 60 * 60))
}

@Test func lengtheningExpiryAppliesWithoutCounting() {
    var counted = false
    let change = expirySettings(enabled: true, days: 7)
        .expiryChange(to: expirySettings(enabled: true, days: 30)) { _ in
            counted = true
            return 99
        }
    #expect(change == .apply)
    #expect(!counted)
}
