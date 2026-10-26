import AppKit

// Wand.app — menu-bar front end. Registers the root helper (SMAppService), shows pipeline
// status from the helper's status file, pairs the remote over CoreBluetooth, and holds the
// dictation hotkey while the remote's Siri button is held (read from its HID button report).
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
