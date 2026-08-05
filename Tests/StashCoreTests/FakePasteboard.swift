import AppKit
import Foundation
@testable import StashCore

@MainActor
final class FakePasteboard: PasteboardReading {
    var changeCount: Int = 0
    var contents: [NSPasteboard.PasteboardType: Data] = [:]
    /// Set directly: file URLs and colours are read through dedicated protocol
    /// methods, not through a raw pasteboard type.
    var files: [URL] = []
    var pasteboardColor: NSColor?

    var availableTypes: [NSPasteboard.PasteboardType] {
        Array(contents.keys)
    }

    func data(forType type: NSPasteboard.PasteboardType) -> Data? {
        contents[type]
    }

    func string(forType type: NSPasteboard.PasteboardType) -> String? {
        contents[type].flatMap { String(data: $0, encoding: .utf8) }
    }

    func image() -> NSImage? {
        nil
    }

    func fileURLs() -> [URL] {
        files
    }

    func color() -> NSColor? {
        pasteboardColor
    }

    /// Replace the whole pasteboard, the way a real copy does.
    func set(_ items: [NSPasteboard.PasteboardType: Data], bumpingChangeCount: Bool = true) {
        contents = items
        files = []
        pasteboardColor = nil
        if bumpingChangeCount {
            changeCount += 1
        }
    }

    func setText(_ text: String) {
        set([.string: Data(text.utf8)])
    }

    func setFiles(_ paths: [String]) {
        set([.string: Data(paths.joined(separator: "\n").utf8)])
        files = paths.map { URL(fileURLWithPath: $0) }
    }

    func setColor(_ color: NSColor) {
        set([:])
        pasteboardColor = color
    }
}
