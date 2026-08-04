import SwiftUI

/// The real macOS 26 system glass material, not a simulated blur.
struct PanelBackground: View {
    var body: some View {
        Color.clear
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}
