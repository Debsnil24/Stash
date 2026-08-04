import AppKit
import Carbon.HIToolbox
import SwiftUI
import StashCore

/// Captures the next key-with-modifiers the user presses and reports it as a Carbon
/// shortcut. An NSView is used because SwiftUI has no way to observe a raw key event
/// with its modifier mask before the system interprets it.
struct ShortcutRecorder: NSViewRepresentable {
    let current: HotkeyShortcut
    let onRecord: (HotkeyShortcut) -> Void

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.onRecord = onRecord
        view.title = current.displayString
        return view
    }

    func updateNSView(_ nsView: RecorderView, context: Context) {
        nsView.onRecord = onRecord
        nsView.title = current.displayString
        nsView.needsDisplay = true
    }

    final class RecorderView: NSView {
        var onRecord: ((HotkeyShortcut) -> Void)?
        var title: String = ""
        private var isRecording = false

        override var acceptsFirstResponder: Bool { true }
        override var intrinsicContentSize: NSSize { NSSize(width: 140, height: 24) }

        override func draw(_ dirtyRect: NSRect) {
            let text = isRecording ? "Press a shortcut…" : title
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: isRecording ? NSColor.secondaryLabelColor : NSColor.labelColor,
            ]
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
            path.stroke()
            let size = text.size(withAttributes: attributes)
            text.draw(
                at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                withAttributes: attributes
            )
        }

        override func mouseDown(with event: NSEvent) {
            isRecording = true
            window?.makeFirstResponder(self)
            needsDisplay = true
        }

        override func keyDown(with event: NSEvent) {
            guard isRecording else { super.keyDown(with: event); return }
            isRecording = false
            needsDisplay = true

            var carbonModifiers: UInt32 = 0
            if event.modifierFlags.contains(.command) { carbonModifiers |= UInt32(cmdKey) }
            if event.modifierFlags.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
            if event.modifierFlags.contains(.option) { carbonModifiers |= UInt32(optionKey) }
            if event.modifierFlags.contains(.control) { carbonModifiers |= UInt32(controlKey) }

            // A bare key with no modifiers would be unusable as a global shortcut.
            guard carbonModifiers != 0 else { return }
            onRecord?(HotkeyShortcut(keyCode: UInt32(event.keyCode), modifiers: carbonModifiers))
        }
    }
}

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var newBundleID = ""
    @State private var selection: String?

    var body: some View {
        Form {
            Section("Shortcut") {
                LabeledContent("Open Stash") {
                    ShortcutRecorder(current: model.currentShortcut) { shortcut in
                        model.updateShortcut(shortcut)
                    }
                    .frame(width: 140, height: 24)
                }

                if let error = model.hotkeyError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }

                Text("""
                ⌘⇧V is the standard Paste and Match Style shortcut in most apps; binding it here \
                shadows that system-wide while Stash runs. ⌥⌘V is the recommended alternative.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)

                Button("Use ⌥⌘V instead") {
                    model.updateShortcut(.optionCommandV)
                }
            }

            Section("Never record from these apps") {
                Text("""
                Matched on bundle identifier. This is best-effort: macOS does not report which \
                app wrote to the clipboard, so Stash infers it from the frontmost app. A copy made \
                during an app switch, or by a background app, may be attributed incorrectly.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)

                List(selection: $selection) {
                    ForEach(model.settingsStore.settings.excludedBundleIDs, id: \.self) { id in
                        Text(id).tag(id)
                    }
                }
                .frame(minHeight: 120)

                HStack {
                    TextField("com.example.app", text: $newBundleID)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") { addBundleID() }
                        .disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Remove") { removeSelected() }
                        .disabled(selection == nil)
                }
            }

            Section("History") {
                LabeledContent("Items", value: "\(model.items.count) shown, cap \(Store.itemCap) unpinned")
                Button("Clear history…", role: .destructive) {
                    try? model.store.deleteAll()
                    model.refresh()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 560)
    }

    private func addBundleID() {
        let trimmed = newBundleID.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var ids = model.settingsStore.settings.excludedBundleIDs
        guard !ids.contains(trimmed) else { newBundleID = ""; return }
        ids.append(trimmed)
        model.applyExcludedBundleIDs(ids)
        newBundleID = ""
    }

    private func removeSelected() {
        guard let selection else { return }
        var ids = model.settingsStore.settings.excludedBundleIDs
        ids.removeAll { $0 == selection }
        model.applyExcludedBundleIDs(ids)
        self.selection = nil
    }
}
