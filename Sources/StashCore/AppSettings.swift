import Foundation
import os

public struct AppSettings: Codable, Equatable, Sendable {
    /// Carbon virtual key code. 9 == kVK_ANSI_V.
    public var hotkeyKeyCode: UInt32 = 9
    /// Carbon modifier mask. 768 == cmdKey (256) | shiftKey (512).
    public var hotkeyModifiers: UInt32 = 768
    /// Bundle identifiers never to record from. Best-effort — see the design spec.
    public var excludedBundleIDs: [String] = []
    public var hasShownAccessibilityExplainer: Bool = false

    public init() {}

    public static let `default` = AppSettings()
}

/// JSON on disk next to the database. Small enough that every write is a full rewrite.
@MainActor
public final class SettingsStore {
    private let url: URL
    private let log = Logger(subsystem: "com.debsnil.stash", category: "settings")

    /// The current settings in memory. Written to disk every time the `settings`
    /// property setter is called. Use `reload()` to re-read from disk without
    /// writing.
    public private(set) var currentSettings: AppSettings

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
            } catch {
                log.error("Could not save settings: \(error.localizedDescription)")
            }
        }
    }

    /// Re-read settings from disk, discarding any in-memory changes.
    public func reload() {
        currentSettings = Self.read(from: url, log: log)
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
