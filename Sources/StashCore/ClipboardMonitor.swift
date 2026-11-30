import AppKit
import Foundation
import os

/// macOS provides no clipboard-change notification, so this polls `changeCount`
/// every 0.2 s. `tick(now:)` is the whole unit of work and is driven manually in tests;
/// `start()` only attaches a timer to it.
@MainActor
public final class ClipboardMonitor {
    public static let pollInterval: TimeInterval = 0.2

    public enum TickOutcome: Equatable, Sendable {
        case noChange
        case selfCaused
        case filtered(PrivacyFilter.Decision)
        case skippedEmpty
        case skippedOversizedImage(byteCount: Int)
        case recorded(hash: String)
        /// The store threw. Reported through `onError`, distinct from an empty copy.
        case failed
    }

    public var filter = PrivacyFilter()
    public var onError: (@MainActor (any Error) -> Void)?

    private let pasteboard: any PasteboardReading
    private let store: Store
    private let frontmostBundleID: @MainActor () -> String?
    private let maxImageBytes: Int
    private let log = Logger(subsystem: "com.debsnil.stash", category: "monitor")

    /// `nil` means "nothing seen yet", so the first tick captures whatever is already
    /// on the pasteboard at launch.
    private var lastSeenChangeCount: Int?
    private var selfCausedChangeCount: Int?
    private var timer: Timer?

    public init(
        pasteboard: any PasteboardReading,
        store: Store,
        frontmostBundleID: @escaping @MainActor () -> String?,
        maxImageBytes: Int = ContentExtractor.maxImageBytes
    ) {
        self.pasteboard = pasteboard
        self.store = store
        self.frontmostBundleID = frontmostBundleID
        self.maxImageBytes = maxImageBytes
    }

    /// Called right after the app writes to the pasteboard, so the resulting change
    /// is not re-recorded as a new copy.
    public func markSelfCausedChange(_ changeCount: Int) {
        selfCausedChangeCount = changeCount
    }

    public func start() {
        guard timer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { _ in
            MainActor.assumeIsolated {
                _ = self.tick(now: Date())
            }
        }
        timer.tolerance = Self.pollInterval / 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    @discardableResult
    public func tick(now: Date) -> TickOutcome {
        let current = pasteboard.changeCount
        guard current != lastSeenChangeCount else { return .noChange }
        lastSeenChangeCount = current

        if current == selfCausedChangeCount {
            selfCausedChangeCount = nil
            return .selfCaused
        }

        let sourceBundleID = frontmostBundleID()
        let decision = filter.decide(
            availableTypes: pasteboard.availableTypes,
            sourceBundleID: sourceBundleID
        )
        guard decision.isAllowed else {
            log.debug("Skipping clipboard change: \(String(describing: decision))")
            return .filtered(decision)
        }

        switch ContentExtractor.extract(from: pasteboard, maxImageBytes: maxImageBytes) {
        case .empty:
            return .skippedEmpty
        case .imageTooLarge(let byteCount):
            return .skippedOversizedImage(byteCount: byteCount)
        case .captured(let content):
            do {
                try store.record(content, sourceBundleID: sourceBundleID, at: now)
                return .recorded(hash: content.contentHash)
            } catch {
                log.error("Failed to record clipboard item: \(error.localizedDescription)")
                onError?(error)
                return .failed
            }
        }
    }
}
