import AppKit
import Foundation

/// Two independent filters, both applied before anything is persisted.
/// Neither filter touches the system clipboard — excluded content still copies and
/// pastes normally, it is simply not recorded.
public struct PrivacyFilter: Equatable, Sendable {
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    public enum Decision: Equatable, Sendable {
        case allow
        case concealed
        case transient
        case excludedApp(String)

        public var isAllowed: Bool { self == .allow }
    }

    /// Bundle identifiers, never display names. Compared case-insensitively because
    /// bundle IDs are case-insensitive in practice.
    public var excludedBundleIDs: Set<String>

    public init(excludedBundleIDs: Set<String> = []) {
        self.excludedBundleIDs = excludedBundleIDs
    }

    public func decide(
        availableTypes: [NSPasteboard.PasteboardType],
        sourceBundleID: String?
    ) -> Decision {
        if availableTypes.contains(Self.concealedType) { return .concealed }
        if availableTypes.contains(Self.transientType) { return .transient }

        // Attribution is a heuristic (NSPasteboard does not report the writer), so an
        // unknown source is allowed rather than blocked.
        if let sourceBundleID,
           excludedBundleIDs.contains(where: { $0.compare(sourceBundleID, options: .caseInsensitive) == .orderedSame }) {
            return .excludedApp(sourceBundleID)
        }

        return .allow
    }
}
