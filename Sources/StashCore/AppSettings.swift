import Foundation
import Observation
import os

public struct AppSettings: Codable, Equatable, Sendable {
    /// Carbon virtual key code. 9 == kVK_ANSI_V.
    public var hotkeyKeyCode: UInt32 = 9
    /// Carbon modifier mask. 768 == cmdKey (256) | shiftKey (512).
    public var hotkeyModifiers: UInt32 = 768
    /// Bundle identifiers never to record from. Best-effort — see the design spec.
    public var excludedBundleIDs: [String] = []
    public var hasShownAccessibilityExplainer: Bool = false

    /// How many unpinned items to keep. Pinned items never count toward it.
    public var historyLimit: Int = 500
    /// Strip formatting on paste, so a snippet lands as plain text in the target app.
    /// The RTF is still kept in history — this only changes what is written out.
    public var pasteAsPlainText: Bool = false
    /// Wipe the whole history when Stash quits. Off by default: a clipboard manager
    /// that forgets everything on quit is not one.
    public var clearHistoryOnQuit: Bool = false
    /// Ask GitHub once per launch whether a newer release exists. The only outbound
    /// request Stash makes; nothing about your history is ever sent.
    public var checkForUpdatesAutomatically: Bool = true

    /// Age-based eviction, independent of `historyLimit`. Off by default: turning
    /// this on for existing users without asking would silently delete their history.
    public var expiryEnabled: Bool = false
    /// How many days after `lastCopiedAt` an unpinned item is evicted, once
    /// `expiryEnabled` is on. A free day count (like `historyLimit` is a free item
    /// count) rather than an enum, so the UI can offer quick presets without
    /// limiting a hand-edited settings file to them.
    public var expiryDays: Int = 14

    /// Bounds the limit so a hand-edited settings file cannot ask for zero or for
    /// something that would take the store minutes to enforce.
    public static let historyLimitRange = 50...2000
    /// 1 day to 1 year. A hand-edited settings file cannot ask for zero (which
    /// would evict everything instantly) or for an unbounded value.
    public static let expiryDaysRange = 1...365

    public var effectiveHistoryLimit: Int {
        min(max(historyLimit, Self.historyLimitRange.lowerBound), Self.historyLimitRange.upperBound)
    }

    public var effectiveExpiryDays: Int {
        min(max(expiryDays, Self.expiryDaysRange.lowerBound), Self.expiryDaysRange.upperBound)
    }

    /// The age past which unpinned items are deleted, or `nil` when expiry is off.
    public var expiryInterval: TimeInterval? {
        guard expiryEnabled else { return nil }
        return TimeInterval(effectiveExpiryDays) * 24 * 60 * 60
    }

    public enum ExpiryChange: Equatable, Sendable {
        case apply
        /// The change would delete this many items at once, so ask first.
        case confirm(deleteCount: Int)
    }

    /// Whether moving to `proposed` needs the user's confirmation. Only turning
    /// expiry on or shortening it can delete anything; turning it off or lengthening
    /// it never does, so those apply without a dialog.
    public func expiryChange(
        to proposed: AppSettings,
        expirableCount: (TimeInterval) -> Int
    ) -> ExpiryChange {
        guard let newInterval = proposed.expiryInterval else { return .apply }
        if let currentInterval = expiryInterval, newInterval >= currentInterval {
            return .apply
        }
        let count = expirableCount(newInterval)
        return count > 0 ? .confirm(deleteCount: count) : .apply
    }

    public init() {}

    /// Decoded key by key with `decodeIfPresent`, so a settings file written by an
    /// older build still loads. Swift's synthesised `Decodable` throws on a missing
    /// key even when the property has a default value, which meant adding any field
    /// silently reset *every* setting — hotkey and exclude list included — on the
    /// next launch.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppSettings()

        func value<T: Decodable>(_ key: CodingKeys, _ default: T) throws -> T {
            try container.decodeIfPresent(T.self, forKey: key) ?? `default`
        }

        hotkeyKeyCode = try value(.hotkeyKeyCode, fallback.hotkeyKeyCode)
        hotkeyModifiers = try value(.hotkeyModifiers, fallback.hotkeyModifiers)
        excludedBundleIDs = try value(.excludedBundleIDs, fallback.excludedBundleIDs)
        hasShownAccessibilityExplainer = try value(
            .hasShownAccessibilityExplainer,
            fallback.hasShownAccessibilityExplainer
        )
        historyLimit = try value(.historyLimit, fallback.historyLimit)
        pasteAsPlainText = try value(.pasteAsPlainText, fallback.pasteAsPlainText)
        clearHistoryOnQuit = try value(.clearHistoryOnQuit, fallback.clearHistoryOnQuit)
        checkForUpdatesAutomatically = try value(
            .checkForUpdatesAutomatically,
            fallback.checkForUpdatesAutomatically
        )
        expiryEnabled = try value(.expiryEnabled, fallback.expiryEnabled)
        expiryDays = try value(.expiryDays, fallback.expiryDays)
    }

    public static let `default` = AppSettings()
}

/// JSON on disk next to the database. Small enough that every write is a full rewrite.
/// `@Observable` so SwiftUI views re-render when `settings` changes — without this,
/// the preset buttons in SettingsView update the stored value but the Stepper display
/// never refreshes because `SettingsStore` was a plain class outside the observation
/// tracking graph.
@MainActor
@Observable
public final class SettingsStore {
    private let url: URL
    private let log = Logger(subsystem: "com.debsnil.stash", category: "settings")

    /// Backing storage for `settings`. A stored property so `@Observable` tracks it;
    /// private so every write goes through the setter that persists it.
    private var currentSettings: AppSettings

    public init(url: URL) {
        self.url = url
        self.currentSettings = Self.read(from: url, log: Logger(subsystem: "com.debsnil.stash", category: "settings"))
    }

    /// Read-write access to settings. Getting returns the in-memory value;
    /// setting persists to disk immediately.
    public var settings: AppSettings {
        get { currentSettings }
        set {
            currentSettings = newValue
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try encoder.encode(newValue).write(to: url, options: .atomic)
                // Reapplied on every write: `.atomic` replaces the file, and with it
                // any permissions set before.
                try FileManager.default.restrictToOwner(url, isDirectory: false)
            } catch {
                log.error("Could not save settings: \(error.localizedDescription)")
            }
        }
    }

    private static func read(from url: URL, log: Logger) -> AppSettings {
        guard let data = try? Data(contentsOf: url) else { return .default }
        do {
            return try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            log.error("Settings file unreadable, using defaults: \(error.localizedDescription)")
            return .default
        }
    }
}
