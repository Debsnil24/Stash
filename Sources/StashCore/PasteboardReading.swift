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
    /// Best-effort image from the pasteboard. `NSImage(pasteboard:)` handles more
    /// TIFF variants than `NSBitmapImageRep(data:)` — critical for macOS screenshots.
    func image() -> NSImage?
    /// File URLs only. A copied web link must not appear here, or every link would
    /// be filed under Files. Empty when the pasteboard carries no files.
    func fileURLs() -> [URL]
    /// A real `NSColor` flavour, as written by color pickers and design tools.
    func color() -> NSColor?
}

@MainActor
public final class SystemPasteboard: PasteboardReading {
    public let pasteboard: NSPasteboard

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    public var changeCount: Int {
        pasteboard.changeCount
    }

    public var availableTypes: [NSPasteboard.PasteboardType] {
        pasteboard.types ?? []
    }

    public func data(forType type: NSPasteboard.PasteboardType) -> Data? {
        pasteboard.data(forType: type)
    }

    public func string(forType type: NSPasteboard.PasteboardType) -> String? {
        pasteboard.string(forType: type)
    }

    public func image() -> NSImage? {
        NSImage(pasteboard: pasteboard)
    }

    public func fileURLs() -> [URL] {
        let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return (objects as? [URL])?.filter(\.isFileURL) ?? []
    }

    public func color() -> NSColor? {
        (pasteboard.readObjects(forClasses: [NSColor.self]) as? [NSColor])?.first
    }
}
