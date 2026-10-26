import AppKit
import SwiftUI

/// Real frosted glass: the desktop behind the window, blurred by the window server, with one
/// light tint on top. Requires a non-opaque window (see MainWindowController).
struct FrostedBackground: View {
    static let tint = Color(red: 0.55, green: 0.66, blue: 1.0)

    var body: some View {
        ZStack {
            BehindWindowBlur()
            Color.white.opacity(0.35)          // lighter, but the desktop still shows through
            Self.tint.opacity(0.05)            // just a hint of the Wand blue
        }
        .ignoresSafeArea()
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
