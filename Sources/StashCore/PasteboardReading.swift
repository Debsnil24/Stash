import AppKit
import Foundation

/// The seam that makes capture testable. `NSPasteboard` cannot be constructed with
/// arbitrary contents in a unit test, so everything reads through this protocol.
@MainActor
public protocol PasteboardReading: AnyObject {
    var changeCount: Int { get }
    /// `NSPasteboard.types` is optional; this is the non-optional form.
    var availableTypes: [NSPasteboard.PasteboardType] { get }
    func data(forType type: NSPasteboard.PasteboardType) -> Data?
    func string(forType type: NSPasteboard.PasteboardType) -> String?
}

@MainActor
public final class SystemPasteboard: PasteboardReading {
    public let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int { pasteboard.changeCount }

    public var availableTypes: [NSPasteboard.PasteboardType] { pasteboard.types ?? [] }

    public func data(forType type: NSPasteboard.PasteboardType) -> Data? {
        pasteboard.data(forType: type)
    }

    public func string(forType type: NSPasteboard.PasteboardType) -> String? {
        pasteboard.string(forType: type)
    }
}
