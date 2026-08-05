import AppKit
import StashCore

/// The paste sequence from the design spec §4:
/// write to the pasteboard -> record the resulting changeCount as self-caused ->
/// close the panel -> restore focus -> synthesise ⌘V.
@MainActor
final class PasteCoordinator {
    enum PasteOutcome: Equatable {
        case pasted
        /// Accessibility was denied: the item is on the clipboard, the user presses ⌘V.
        case copiedOnly
    }

    private let pasteboard: NSPasteboard
    private let monitor: ClipboardMonitor
    private let panel: PanelController

    init(pasteboard: NSPasteboard = .general, monitor: ClipboardMonitor, panel: PanelController) {
        self.pasteboard = pasteboard
        self.monitor = monitor
        self.panel = panel
    }

    /// When true, formatted items are written as plain text only. The RTF stays in
    /// history — this changes what goes out, not what is kept.
    var pasteAsPlainText = false

    @discardableResult
    func paste(_ item: ClipboardItem, imageStore: ImageStore) -> PasteOutcome {
        write(item, imageStore: imageStore)
        monitor.markSelfCausedChange(pasteboard.changeCount)

        panel.hide(restoringFocus: true)

        guard Paster.isTrusted else { return .copiedOnly }

        // Give the previous app a moment to become frontmost before the keystroke lands.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            Paster.synthesizeCommandV()
        }
        return .pasted
    }

    /// Every branch declares its types before writing. `NSPasteboard` rejects a
    /// `setString`/`setData` for a type that was not declared after `clearContents()`,
    /// which previously made plain-text and image pastes fail silently.
    private func write(_ item: ClipboardItem, imageStore: ImageStore) {
        pasteboard.clearContents()
        switch item.kind {
        case .text, .link:
            let rtfData = pasteAsPlainText ? nil : item.rtfData
            var types: [NSPasteboard.PasteboardType] = []
            if rtfData != nil { types.append(.rtf) }
            if item.kind == .link { types.append(.URL) }
            types.append(.string)
            pasteboard.declareTypes(types, owner: nil)

            if let rtfData {
                pasteboard.setData(rtfData, forType: .rtf)
            }
            let value = item.text ?? ""
            if item.kind == .link {
                // `.URL` as well as plain text, so receivers that expect a link
                // (browsers, Mail, note apps) get one instead of a string.
                pasteboard.setString(value, forType: .URL)
            }
            // Plain text alongside everything else, so apps that take only strings
            // still paste something.
            pasteboard.setString(value, forType: .string)

        case .image:
            pasteboard.declareTypes([.png], owner: nil)
            if let filename = item.imageFilename, let png = imageStore.data(forFilename: filename) {
                pasteboard.setData(png, forType: .png)
            }

        case .file:
            // One pasteboard item per file, which is what Finder and open panels
            // expect for a multi-file paste. `writeObjects` declares the types, so
            // the legacy `declareTypes`/`setString` pair must not be mixed in here.
            let items = item.filePaths.map { path -> NSPasteboardItem in
                let pbItem = NSPasteboardItem()
                pbItem.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
                pbItem.setString(path, forType: .string)
                return pbItem
            }
            pasteboard.writeObjects(items)

        case .color:
            let hex = item.text ?? ""
            let pbItem = NSPasteboardItem()
            pbItem.setString(hex, forType: .string)
            if let color = NSColor(hexString: hex),
               let data = color.pasteboardPropertyList(forType: .color) as? Data
            {
                pbItem.setData(data, forType: .color)
            }
            pasteboard.writeObjects([pbItem])
        }
    }
}
