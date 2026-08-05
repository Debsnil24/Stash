import SwiftUI

/// The real macOS 26 system glass material, not a simulated blur.
///
/// This is the *only* place the panel's corner radius is applied. `PanelView`
/// previously clipped a second rounded rect on top of the glass, doubling the
/// antialiasing at every corner.
struct PanelBackground: View {
    static let cornerRadius: CGFloat = 16

    var body: some View {
        Color.clear
            .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
            .ignoresSafeArea()
    }
}
