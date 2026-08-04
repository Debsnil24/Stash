import AppKit
import Foundation
import Testing
@testable import StashCore

@Test func plainTextFromAnUnlistedAppIsAllowed() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: "com.apple.Safari") == .allow)
}

@Test func concealedMarkerIsSkipped() {
    let filter = PrivacyFilter()
    let decision = filter.decide(
        availableTypes: [.string, PrivacyFilter.concealedType],
        sourceBundleID: "com.apple.Safari"
    )
    #expect(decision == .concealed)
}

@Test func transientMarkerIsSkipped() {
    let filter = PrivacyFilter()
    let decision = filter.decide(
        availableTypes: [.string, PrivacyFilter.transientType],
        sourceBundleID: nil
    )
    #expect(decision == .transient)
}

@Test func excludedBundleIDIsSkipped() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    let decision = filter.decide(availableTypes: [.string], sourceBundleID: "com.1password.1password")
    #expect(decision == .excludedApp("com.1password.1password"))
}

@Test func exclusionMatchesBundleIDCaseInsensitivelyButNotDisplayName() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: "COM.1Password.1Password")
            == .excludedApp("COM.1Password.1Password"))
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: "1Password") == .allow)
}

@Test func unknownSourceAppIsAllowedBecauseAttributionIsBestEffort() {
    let filter = PrivacyFilter(excludedBundleIDs: ["com.1password.1password"])
    #expect(filter.decide(availableTypes: [.string], sourceBundleID: nil) == .allow)
}

@Test func markersWinOverAppAllowance() {
    let filter = PrivacyFilter()
    let decision = filter.decide(
        availableTypes: [PrivacyFilter.concealedType, PrivacyFilter.transientType],
        sourceBundleID: "com.apple.Safari"
    )
    #expect(decision == .concealed)
}
