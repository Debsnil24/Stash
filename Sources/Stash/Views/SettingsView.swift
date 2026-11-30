import AppKit
import Carbon.HIToolbox
import StashCore
import SwiftUI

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
        private var trackingArea: NSTrackingArea?
        private var isHovering = false

        override var acceptsFirstResponder: Bool { true }
        override var intrinsicContentSize: NSSize { NSSize(width: 150, height: 26) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .activeInKeyWindow],
                owner: self
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            isHovering = true
            needsDisplay = true
            NSCursor.pointingHand.set()
        }

        override func mouseExited(with event: NSEvent) {
            isHovering = false
            needsDisplay = true
            NSCursor.arrow.set()
        }

        override func draw(_ dirtyRect: NSRect) {
            let text = isRecording ? "Press a shortcut…" : title
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: isRecording ? .regular : .medium),
                .foregroundColor: isRecording ? NSColor.secondaryLabelColor : NSColor.labelColor,
            ]

            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            if isRecording {
                NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            } else if isHovering {
                NSColor.separatorColor.withAlphaComponent(0.35).setFill()
            } else {
                NSColor.clear.setFill()
            }
            shape.fill()
            (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
            shape.lineWidth = isRecording ? 1.5 : 1
            shape.stroke()

            let size = text.size(withAttributes: attributes)
            text.draw(
                at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                withAttributes: attributes
            )
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            setRecording(true)
        }

        private func setRecording(_ recording: Bool) {
            isRecording = recording
            needsDisplay = true
            // VoiceOver reads the value, which changes while recording.
            NSAccessibility.post(element: self, notification: .valueChanged)
        }

        /// Escape cancels the recording instead of being captured as a shortcut —
        /// otherwise there is no way out of the recorder once it is armed.
        override func keyDown(with event: NSEvent) {
            guard isRecording else {
                // Space or Return arms it from the keyboard, the way a button presses.
                if [kVK_Space, kVK_Return].contains(Int(event.keyCode)) {
                    setRecording(true)
                } else {
                    super.keyDown(with: event)
                }
                return
            }

            if Int(event.keyCode) == kVK_Escape {
                setRecording(false)
                return
            }

            // ⇧ alone is not enough: a global ⇧V would swallow every capital V typed
            // anywhere. Stays armed after the beep so the user can try again.
            guard !event.modifierFlags.intersection([.command, .option, .control]).isEmpty else {
                NSSound.beep()
                return
            }

            var carbonModifiers: UInt32 = 0
            if event.modifierFlags.contains(.command) { carbonModifiers |= UInt32(cmdKey) }
            if event.modifierFlags.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
            if event.modifierFlags.contains(.option) { carbonModifiers |= UInt32(optionKey) }
            if event.modifierFlags.contains(.control) { carbonModifiers |= UInt32(controlKey) }

            setRecording(false)
            onRecord?(HotkeyShortcut(keyCode: UInt32(event.keyCode), modifiers: carbonModifiers))
        }

        /// Tabbing or clicking away disarms it, so it never captures a later keystroke
        /// the user meant for something else.
        override func resignFirstResponder() -> Bool {
            if isRecording { setRecording(false) }
            return super.resignFirstResponder()
        }

        // MARK: Focus ring and accessibility — a custom NSView gets neither for free.

        override var focusRingMaskBounds: NSRect { bounds }

        override func drawFocusRingMask() {
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }

        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .button }
        override func accessibilityLabel() -> String? { "Shortcut to open Stash" }
        override func accessibilityValue() -> Any? { isRecording ? "Press a shortcut" : title }

        override func accessibilityPerformPress() -> Bool {
            window?.makeFirstResponder(self)
            setRecording(true)
            return true
        }
    }
}

// MARK: - Settings

/// One place that knows how to read the bundle's version, so the About pane, the
/// corner stamp and the update check cannot disagree.
enum AppVersion {
    static var marketing: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static var build: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    /// `v1.0.0 (3)`, or `dev` when running outside a bundle.
    static var short: String {
        guard let marketing else { return "dev" }
        return build.map { "v\(marketing) (\($0))" } ?? "v\(marketing)"
    }

    static var long: String {
        guard let marketing else { return "Development build" }
        return build.map { "Version \(marketing) (\($0))" } ?? "Version \(marketing)"
    }
}

// MARK: - General

struct GeneralSettings: View {
    @Bindable var model: AppModel
    /// Mirrors `SMAppService`, which is not observable, so the toggle needs local
    /// state that is re-read whenever the pane appears.
    @State private var opensAtLogin = false
    /// Same for Accessibility: `AXIsProcessTrusted()` is a poll, not a publisher, so
    /// this re-reads on appear and on a timer while the pane is open — the user is
    /// likely to be granting it in System Settings right now.
    @State private var isTrusted = Paster.isTrusted
    @State private var isConfirmingClear = false
    /// Shown in this pane: the panel's status bar is not visible from Settings.
    @State private var clearError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open Stash at login", isOn: Binding(
                    get: { opensAtLogin },
                    set: { newValue in
                        model.setOpensAtLogin(newValue)
                        opensAtLogin = model.opensAtLogin
                    }
                ))
                .disabled(!model.canOpenAtLogin)

                if !model.canOpenAtLogin {
                    Text("""
                    Available once Stash is running from Stash.app. The bare executable \
                    built by `swift run` has no bundle for macOS to register.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Toggle("Check for updates at launch", isOn: binding(\.checkForUpdatesAutomatically))
                Text("""
                Asks GitHub once per launch whether a newer release exists. This is the \
                only network request Stash makes — nothing about your clipboard is sent.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            } header: {
                Text("Startup")
            }

            Section {
                LabeledContent("Accessibility") {
                    HStack(spacing: 8) {
                        Label(
                            isTrusted ? "Granted" : "Not granted",
                            systemImage: isTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(isTrusted ? Color.green : Color.orange)
                        .font(.callout)

                        if !isTrusted {
                            Button("Open…") { Paster.openAccessibilitySettings() }
                                .controlSize(.small)
                        }
                    }
                }

                if !isTrusted {
                    Text("""
                    Without it Stash still copies the item you pick — you press ⌘V yourself. \
                    macOS ties this permission to the app's code signature, so an unsigned \
                    build loses it every time it is rebuilt; remove the old Stash entry in \
                    System Settings and add the new one.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } header: {
                Text("Permissions")
            }

            Section {
                Toggle("Paste as plain text", isOn: binding(\.pasteAsPlainText))
                Text("""
                Formatting is still kept in your history — this only changes what Stash \
                writes out when you paste.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            } header: {
                Text("Pasting")
            }

            Section {
                LabeledContent("Keep") {
                    HStack(spacing: 8) {
                        Stepper(
                            value: binding(\.historyLimit),
                            in: AppSettings.historyLimitRange,
                            step: 50
                        ) {
                            Text("\(model.settingsStore.settings.effectiveHistoryLimit) items")
                                .monospacedDigit()
                        }
                    }
                }

                Text("""
                Pinned items are exempt: they never count toward the limit and are never \
                evicted. Images have a separate 500 MB budget.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)

                LabeledContent("Stored now", value: "\(model.totalCount) items")

                Toggle("Clear history when Stash quits", isOn: binding(\.clearHistoryOnQuit))

                Button("Clear history now…", role: .destructive) {
                    isConfirmingClear = true
                }
                .confirmationDialog(
                    "Delete all \(model.totalCount) items?",
                    isPresented: $isConfirmingClear
                ) {
                    Button("Delete All", role: .destructive) { clearHistory() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Pinned items are deleted too. This cannot be undone.")
                }

                if let clearError {
                    Label(clearError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            } header: {
                Text("History")
            }

            Section {
                Toggle("Delete items after they get old", isOn: Binding(
                    get: { model.settingsStore.settings.expiryEnabled },
                    set: { newValue in model.requestExpiryChange(enabled: newValue, days: model.settingsStore.settings.effectiveExpiryDays) }
                ))

                if model.settingsStore.settings.expiryEnabled {
                    LabeledContent("Delete after") {
                        HStack(spacing: 8) {
                            Stepper(
                                value: Binding(
                                    get: { model.settingsStore.settings.effectiveExpiryDays },
                                    set: { newValue in model.requestExpiryChange(enabled: true, days: newValue) }
                                ),
                                in: AppSettings.expiryDaysRange,
                                step: 1
                            ) {
                                Text("\(model.settingsStore.settings.effectiveExpiryDays) days")
                                    .monospacedDigit()
                            }
                        }
                    }

                    HStack {
                        Button("1 week") { model.requestExpiryChange(enabled: true, days: 7) }
                        Button("2 weeks") { model.requestExpiryChange(enabled: true, days: 14) }
                        Button("3 weeks") { model.requestExpiryChange(enabled: true, days: 21) }
                        Button("1 month") { model.requestExpiryChange(enabled: true, days: 30) }
                    }
                    .controlSize(.small)
                }

                Text("""
                Unpinned items older than this are deleted, no matter how many items are \
                in your history. Pinned items are exempt: they are never evicted by this or \
                the item count above.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            } header: {
                Text("Expiry")
            }
        }
        .formStyle(.grouped)
        .alert(
            "Delete \(model.pendingExpiryChange?.deleteCount ?? 0) item\(model.pendingExpiryChange?.deleteCount == 1 ? "" : "s")?",
            isPresented: Binding(
                get: { model.pendingExpiryChange != nil },
                set: { if !$0 { model.cancelPendingExpiryChange() } }
            )
        ) {
            Button("Delete \(model.pendingExpiryChange?.deleteCount ?? 0) Item\(model.pendingExpiryChange?.deleteCount == 1 ? "" : "s")", role: .destructive) {
                model.confirmPendingExpiryChange()
            }
            Button("Cancel", role: .cancel) {
                model.cancelPendingExpiryChange()
            }
        } message: {
            if let pending = model.pendingExpiryChange {
                Text(pending.deleteCount == 1
                     ? "1 unpinned item is older than the new expiry duration and will be deleted immediately. Pinned items are not affected."
                     : "\(pending.deleteCount) unpinned items are older than the new expiry duration and will be deleted immediately. Pinned items are not affected.")
            } else {
                Text("")
            }
        }
        .onAppear {
            opensAtLogin = model.opensAtLogin
            isTrusted = Paster.isTrusted
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            isTrusted = Paster.isTrusted
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { model.settingsStore.settings[keyPath: keyPath] },
            set: { newValue in model.updateSettings { $0[keyPath: keyPath] = newValue } }
        )
    }

    private func clearHistory() {
        do {
            try model.store.deleteAll()
            clearError = nil
        } catch {
            clearError = "Could not clear history: \(error.localizedDescription)"
        }
        model.refresh()
    }
}

// MARK: - Shortcut

struct ShortcutSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Open Stash") {
                    ShortcutRecorder(current: model.currentShortcut) { shortcut in
                        model.updateShortcut(shortcut)
                    }
                    .frame(width: 150, height: 26)
                }

                Text("Click the field, then press the combination you want.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let error = model.hotkeyError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            } header: {
                Text("Global shortcut")
            }

            Section {
                Text("""
                ⌘⇧V is the standard Paste and Match Style shortcut in most apps; binding it \
                here shadows that system-wide while Stash runs. ⌥⌘V collides with nothing \
                standard.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack {
                    Button("Use ⌥⌘V") { model.updateShortcut(.optionCommandV) }
                    Button("Use ⌘⇧V") { model.updateShortcut(.commandShiftV) }
                }
            } header: {
                Text("Suggestions")
            }

            Section {
                shortcutRow("↩", "Paste the selection")
                shortcutRow("⌘1 – ⌘9", "Paste that row directly")
                shortcutRow("↑ ↓", "Move the selection")
                shortcutRow("⇧ ↑ ↓", "Extend the selection")
                shortcutRow("⌘ click", "Add or remove one row")
                shortcutRow("⇧ click", "Select a range")
                shortcutRow("⌘⌫", "Delete the selection")
                shortcutRow("esc", "Clear search, then filter, then close")
                Text("""
                Selecting several rows and pressing ↩ pastes them as one block, oldest \
                copy first. Images are left out — they have no text to join.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            } header: {
                Text("Inside the panel")
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ keys: String, _ description: String) -> some View {
        LabeledContent(description) {
            Text(keys)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
    }
}

// MARK: - Privacy

struct PrivacySettings: View {
    @Bindable var model: AppModel
    @State private var newBundleID = ""
    @State private var selection: String?

    var body: some View {
        Form {
            Section {
                Label(
                    "Content marked concealed by password managers is never recorded.",
                    systemImage: "lock.fill"
                )
                .font(.callout)

                Label(
                    "Text that looks like an AWS key, a GitHub token or a private key is never recorded.",
                    systemImage: "key.fill"
                )
                .font(.callout)

                Label(
                    "Your clipboard never leaves this Mac. The only network request is the optional update check.",
                    systemImage: "wifi.slash"
                )
                .font(.callout)
            } header: {
                Text("Always on")
            }

            Section {
                Text("""
                Applies to copies made while that app is frontmost. \
                Matched on bundle identifier. This is best-effort: macOS does not report \
                which app wrote to the clipboard, so Stash infers it from the frontmost app. \
                A copy made during an app switch, or by a background app, may be attributed \
                incorrectly.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)

                List(selection: $selection) {
                    ForEach(model.settingsStore.settings.excludedBundleIDs, id: \.self) { id in
                        Text(id).tag(id)
                    }
                }
                .frame(minHeight: 120)
                .overlay {
                    if model.settingsStore.settings.excludedBundleIDs.isEmpty {
                        Text("No excluded apps")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                HStack {
                    TextField("com.example.app", text: $newBundleID)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { addBundleID() }
                    Button("Add") { addBundleID() }
                        .disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Remove") { removeSelected() }
                        .disabled(selection == nil)
                }
            } header: {
                Text("Never record from these apps")
            }
        }
        .formStyle(.grouped)
    }

    private func addBundleID() {
        let trimmed = newBundleID.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var ids = model.settingsStore.settings.excludedBundleIDs
        guard !ids.contains(trimmed) else { newBundleID = ""; return }
        ids.append(trimmed)
        model.updateSettings { $0.excludedBundleIDs = ids }
        newBundleID = ""
    }

    private func removeSelected() {
        guard let selection else { return }
        var ids = model.settingsStore.settings.excludedBundleIDs
        ids.removeAll { $0 == selection }
        model.updateSettings { $0.excludedBundleIDs = ids }
        self.selection = nil
    }
}

// MARK: - About

struct AboutPane: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            Spacer()

            if let icon = NSApplication.shared.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 88, height: 88)
            }

            VStack(spacing: 4) {
                Text("Stash")
                    .font(.system(size: 22, weight: .semibold))
                Text(AppVersion.long)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("Clipboard history for macOS. Everything stays on this Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            updateSection
                .frame(height: 46)

            Spacer()

            HStack(spacing: 4) {
                Text("Made with")
                Image(systemName: "heart.fill")
                    .foregroundStyle(.pink)
                Text("by Debsnil Samudra")
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The button and its result share one slot of fixed height, so the pane does not
    /// jump as the state changes.
    @ViewBuilder
    private var updateSection: some View {
        VStack(spacing: 6) {
            switch model.updateChecker.state {
            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").font(.caption).foregroundStyle(.secondary)
                }

            case .available(let version, let url):
                Button("Download \(version)") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.borderedProminent)
                Text("A newer version is available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            case .upToDate:
                Label("Stash is up to date", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                checkButton

            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(.secondary)
                checkButton

            case .idle:
                checkButton
            }
        }
    }

    private var checkButton: some View {
        Button("Check for Updates") {
            Task { await model.updateChecker.check() }
        }
        .controlSize(.small)
    }
}
