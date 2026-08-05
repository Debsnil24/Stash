import AppKit
import Foundation

/// Bundle identifier → display name and icon.
///
/// The previous implementation walked `NSWorkspace.shared.runningApplications`
/// from a computed property that SwiftUI reads inside `body`, once per visible row
/// per render pass. It also fell back to the raw bundle ID when the source app had
/// since quit, so the same row's label flipped between "Safari" and
/// "com.apple.Safari" depending on what was running.
///
/// `URLForApplication(withBundleIdentifier:)` resolves installed apps whether or not
/// they are running, so the answer is stable, and both lookups are memoised.
@MainActor
public enum AppInfoCache {
    private static var names: [String: String] = [:]
    private static var icons: [String: NSImage?] = [:]

    public static func displayName(for bundleID: String) -> String {
        if let cached = names[bundleID] { return cached }

        let resolved = applicationURL(for: bundleID)
            .flatMap { Bundle(url: $0)?.displayName }
            ?? NSWorkspace.shared.runningApplications
                .first { $0.bundleIdentifier == bundleID }?
                .localizedName
            ?? bundleID

        names[bundleID] = resolved
        return resolved
    }

    public static func icon(for bundleID: String) -> NSImage? {
        if let cached = icons[bundleID] { return cached }

        let resolved = applicationURL(for: bundleID).map { NSWorkspace.shared.icon(forFile: $0.path) }
        icons[bundleID] = resolved
        return resolved
    }

    private static func applicationURL(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
}

private extension Bundle {
    var displayName: String? {
        (object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (object(forInfoDictionaryKey: "CFBundleName") as? String)
    }
}
