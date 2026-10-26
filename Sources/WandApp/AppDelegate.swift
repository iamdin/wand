import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let buttons = RemoteButtons()
    private let hold = DictationHold()
    private let state = AppState()
    private let mappings = KeyMappings()
    private let pairing = PairingModel()
    private let micTester = MicTester()
    private lazy var remapper = KeyRemapper(mappings: mappings)
    private let mediaKeys = MediaKeySuppressor()
    private var previousButtons: RemoteButton = []
    private var mainWindow: MainWindowController?
    private var refreshTimer: Timer?
    /// When the bundle was replaced, launchd may refuse to spawn the daemon it registered earlier
    /// (exit 78), or keep running the old helper. One automatic re-registration per launch repairs that.
    private var helperMissingSince: Date?
    private var autoReregistered = false
    /// Keeps the approval checkmark through a re-register. See `OnboardingPlan.approvalLatch`.
    private var helperApprovalLatch: Date?

    private let remoteItem = NSMenuItem()
    private let daemonItem = NSMenuItem()
    private let siriItem = NSMenuItem()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.write("launch version=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "?") accessibility=\(Accessibility.isTrusted)")
        setIcon(dictating: false)
        buildMenu()

        hold.onChange = { [weak self] holding in
            guard let self else { return }
            // The sound check only records while its switch is on and Wand's window is in front;
            // releasing always ends a take.
            if !holding || self.soundCheckActive { self.micTester.siri(pressed: holding) }
            self.setIcon(dictating: holding)
            self.state.dictating = holding
            self.siriItem.title = holding ? L("Siri key: held, dictating") : L("Siri key: not pressed")
        }
        // While the sound check records, the remote sends no configured keys at all.
        hold.shouldSendHotkey = { [weak self] in !(self?.soundCheckActive ?? false) }
        remapper.isSuspended = { [weak self] in self?.soundCheckActive ?? false }
        // Mapped media buttons (volume, mute, play/pause, power) must not also act on the system;
        // unmapped ones keep the system behaviour, and so does everything while recording.
        mediaKeys.shouldSuppress = { [weak self] key in
            guard let self else { return false }
            return !self.soundCheckActive && !self.mappings.binding(for: key).isNone
        }
        mediaKeys.start()
        buttons.onButtonsChanged = { [weak self] pressed in
            guard let self else { return }
            self.mediaKeys.noteEdges(pressed.symmetricDifference(self.previousButtons))
            self.previousButtons = pressed
            self.state.pressed = pressed
            self.hold.siri(pressed: pressed.contains(.siri))
            self.remapper.update(pressed)
        }
        buttons.onConnectionChanged = { [weak self] connected in
            guard let self else { return }
            if !connected {
                self.hold.release()
                self.remapper.releaseAll()
            }
            self.refresh()
        }
        buttons.start()

        // Explain in the setup card first. Its buttons open Login Items and Accessibility;
        // refresh() still registers the helper quietly so the Login Items row exists.

        // The record switch turns itself off when the user leaves Wand: the microphone is not kept
        // open in the background, and Siri goes back to normal dictation.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.micTester.setArmed(false) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refresh()
                self.pairing.resumeIfBlocked(remoteConnected: self.state.remoteConnected)
                self.micTester.recheckAfterSettings()
            }
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
        showMainWindow()
    }

    /// Recording switch on, and Wand in front where the user can see the take.
    private var soundCheckActive: Bool {
        micTester.armed && NSApp.isActive && mainWindow?.window?.isVisible == true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hold.release()
        remapper.releaseAll()
    }

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: L("Open Wand…"), action: #selector(showMainWindow), keyEquivalent: "o").target = self
        menu.addItem(.separator())
        for item in [remoteItem, daemonItem, siriItem] {
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Re-register Background Service"), action: #selector(reregisterDaemon), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Open Logs Folder"), action: #selector(openLogs), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Quit Wand"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private func refresh() {
        state.remoteConnected = buttons.isConnected
        state.accessibilityTrusted = Accessibility.isTrusted
        if state.accessibilityTrusted { mediaKeys.start() }
        remoteItem.title = buttons.isConnected ? L("Remote: connected") : L("Remote: not connected")

        let status = HelperStatus.load()
        let alive = status?.helperAlive ?? false
        state.helperRunning = alive
        let approvedNow = alive || DaemonService.status == .enabled
        if approvedNow { helperApprovalLatch = nil }
        state.helperApproved = OnboardingPlan.approvalVisible(approvedNow: approvedNow, latchUntil: helperApprovalLatch)
        state.driverInstalled = alive && (status?.driverInstalled ?? false)
        if alive {
            helperMissingSince = nil
            daemonItem.title = L("Background service: running")
            state.helperDetail = L("Running.")
            if !autoReregistered, status?.isOutdated == true {
                autoReregistered = true
                AppLog.write("running helper differs from bundled helper; re-registering")
                noteHelperReregister()
            }
        } else if DaemonService.status == .enabled {
            daemonItem.title = L("Background service: starting")
            state.helperDetail = L("Allowed, starting…")
            helperMissingSince = helperMissingSince ?? Date()
            if !autoReregistered, Date().timeIntervalSince(helperMissingSince!) > 8 {
                autoReregistered = true
                AppLog.write("helper enabled but not running for 8 s; re-registering")
                noteHelperReregister()
            }
        } else {
            daemonItem.title = L("Background service: ") + DaemonService.statusText
            state.helperDetail = L("Wand uses it to read the remote's voice and install the “Wand” microphone. Allow Wand in Login Items & Extensions (asks for your password once).")
            DaemonService.registerIfNeeded()
        }
        if !hold.isHolding { siriItem.title = L("Siri key: not pressed") }
    }

    private func setIcon(dictating: Bool) {
        let name = dictating ? "mic.fill" : "appletvremote.gen4"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Wand")
    }

    // MARK: Actions

    @objc private func showMainWindow() {
        if mainWindow == nil {
            let view = MainView(state: state, mappings: mappings, pairing: pairing, micTester: micTester,
                                approveHelper: { DaemonService.register(); DaemonService.openSettings() },
                                openAccessibility: { Accessibility.ask() },
                                retryHelper: { [weak self] in self?.retryBackgroundService() })
            mainWindow = MainWindowController(rootView: view)
        }
        mainWindow?.show()
    }

    @objc private func reregisterDaemon() { noteHelperReregister(); refresh() }

    private func retryBackgroundService() {
        noteHelperReregister()
        refresh()
    }

    private func noteHelperReregister() {
        helperApprovalLatch = Date().addingTimeInterval(OnboardingPlan.approvalLatch)
        DaemonService.reregister()
    }

    @objc private func openLogs() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Wand")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
