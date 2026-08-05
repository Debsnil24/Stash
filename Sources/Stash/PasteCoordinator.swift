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

    enum MultiPasteResult: Equatable {
        case pasted(PasteOutcome, skippedImages: Int)
        /// Every selected item was an image, so there was nothing to combine.
        case nothingToCombine(imageCount: Int)
    }

    /// Pastes a selection as a single block — one paste, one undo step in the target
    /// app, which is the point of doing this rather than firing several pastes.
    @discardableResult
    func paste(_ items: [ClipboardItem], imageStore: ImageStore) -> MultiPasteResult {
        guard items.count > 1 else {
            guard let item = items.first else { return .nothingToCombine(imageCount: 0) }
            return .pasted(paste(item, imageStore: imageStore), skippedImages: 0)
        }

        let plan = PasteComposer.plan(for: items)

        switch plan.payload {
        case .nothing:
            return .nothingToCombine(imageCount: plan.skippedImageCount)

        case .files(let paths):
            pasteboard.clearContents()
            // `writeObjects` declares the types itself, so the legacy
            // `declareTypes`/`setString` pair must not be mixed in here.
            pasteboard.writeObjects(paths.map { path -> NSPasteboardItem in
                let pbItem = NSPasteboardItem()
                pbItem.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
                pbItem.setString(path, forType: .string)
                return pbItem
            })

        case .text(let text):
            pasteboard.clearContents()
            pasteboard.declareTypes([.string], owner: nil)
            pasteboard.setString(text, forType: .string)
        }

        return .pasted(deliver(), skippedImages: plan.skippedImageCount)
    }

    @discardableResult
    func paste(_ item: ClipboardItem, imageStore: ImageStore) -> PasteOutcome {
        write(item, imageStore: imageStore)
        return deliver()
    }

    /// The tail of every paste, single or multi: claim the pasteboard change as our
    /// own, close the panel, restore focus, then synthesise ⌘V.
    private func deliver() -> PasteOutcome {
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
