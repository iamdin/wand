import AppKit
import ServiceManagement

// RemoteMic menu-bar app. Spike stage: register the root daemon through SMAppService and show status.

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let daemon = SMAppService.daemon(plistName: RemoteMic.daemonPlistName)
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "RemoteMic")
        let menu = NSMenu()
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Register daemon", action: #selector(register), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Unregister daemon", action: #selector(unregister), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Login Items settings", action: #selector(openSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
        if daemon.status == .notRegistered { register() }
    }

    @objc private func register() {
        do { try daemon.register() } catch { report("register failed: \(error)") }
        refresh()
        if daemon.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc private func unregister() {
        do { try daemon.unregister() } catch { report("unregister failed: \(error)") }
        refresh()
    }

    @objc private func openSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func refresh() {
        let text: String
        switch daemon.status {
        case .notRegistered: text = "not registered"
        case .enabled: text = "enabled"
        case .requiresApproval: text = "requires approval (Login Items)"
        case .notFound: text = "not found"
        @unknown default: text = "unknown"
        }
        statusLine.title = "Daemon: " + text
    }

    private func report(_ message: String) {
        NSLog("RemoteMic: %@", message)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
