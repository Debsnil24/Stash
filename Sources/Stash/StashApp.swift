import AppKit
import SwiftUI
import StashCore

@main
struct StashApp: App {
    @State private var model: AppModel?
    @State private var launchError: String?

    var body: some Scene {
        MenuBarExtra("Stash", systemImage: "doc.on.clipboard") {
            if let model {
                Text("\(model.items.count) items")
                Divider()
                SettingsLink { Text("Settings…") }
            } else if let launchError {
                Text(launchError)
            }
            Divider()
            Button("Quit Stash") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .menuBarExtraStyle(.menu)

        Settings {
            if let model {
                SettingsView(model: model)
            } else {
                Text(launchError ?? "Starting…").padding()
            }
        }
    }

    init() {
        do {
            let model = try AppModel.live()
            model.startMonitoring()
            model.panel.setContent(
                Text("Panel content arrives in Task 12")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
            model.registerHotkey()
            _model = State(initialValue: model)
        } catch {
            _launchError = State(initialValue: "Stash could not start: \(error.localizedDescription)")
        }
    }
}

// Replaced by Views/SettingsView.swift in Task 13.
struct SettingsView: View {
    let model: AppModel
    var body: some View {
        Text("Settings").padding(40)
    }
}
