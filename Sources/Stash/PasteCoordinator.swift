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

    private func write(_ item: ClipboardItem, imageStore: ImageStore) {
        pasteboard.clearContents()
        switch item.kind {
        case .text:
            pasteboard.setString(item.text ?? "", forType: .string)
        case .richText:
            // Declare both types up front — some receivers only see the first type
            // written after `clearContents()`.
            pasteboard.declareTypes([.rtf, .string], owner: nil)
            if let rtf = item.rtfData {
                pasteboard.setData(rtf, forType: .rtf)
            }
            // Plain text alongside RTF, so apps that cannot take RTF still paste something.
            pasteboard.setString(item.text ?? "", forType: .string)
        case .image:
            if let filename = item.imageFilename, let png = imageStore.data(forFilename: filename) {
                pasteboard.setData(png, forType: .png)
            }
        }
    }
}
