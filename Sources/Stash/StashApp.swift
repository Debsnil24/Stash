import SwiftUI

@main
struct StashApp: App {
    var body: some Scene {
        MenuBarExtra("Stash", systemImage: "doc.on.clipboard") {
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
    }
}
