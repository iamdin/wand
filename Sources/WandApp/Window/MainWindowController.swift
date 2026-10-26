import AppKit
import SwiftUI

/// Hosts `MainView`. While the window is open Wand behaves like a regular app (Dock icon,
/// Cmd-Tab); when it closes it goes back to living in the menu bar only.
final class MainWindowController: NSWindowController, NSWindowDelegate {
    init(rootView: MainView) {
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Wand"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        // Transparent so FrostedBackground can blur the desktop behind the window.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setContentSize(NSSize(width: 1040, height: 800))
        window.contentMinSize = NSSize(width: 940, height: 700)
        window.center()
        window.setFrameAutosaveName("WandMainWindow2")
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}
