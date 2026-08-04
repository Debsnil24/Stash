import AppKit
import SwiftUI

/// The real system material behind the panel, not a simulated blur.
/// Task 15 swaps this for the Liquid Glass material once the exact API is confirmed;
/// `NSVisualEffectView` is the known-good primitive to build against until then.
struct PanelBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
