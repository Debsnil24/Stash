import AppKit
import Foundation
@testable import StashCore

@MainActor
final class FakePasteboard: PasteboardReading {
    var changeCount: Int = 0
    var contents: [NSPasteboard.PasteboardType: Data] = [:]

    var availableTypes: [NSPasteboard.PasteboardType] { Array(contents.keys) }

    func data(forType type: NSPasteboard.PasteboardType) -> Data? {
        contents[type]
    }

    func string(forType type: NSPasteboard.PasteboardType) -> String? {
        contents[type].flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Replace the whole pasteboard, the way a real copy does.
    func set(_ items: [NSPasteboard.PasteboardType: Data], bumpingChangeCount: Bool = true) {
        contents = items
        if bumpingChangeCount { changeCount += 1 }
    }

    func setText(_ text: String) {
        set([.string: Data(text.utf8)])
    }
}
