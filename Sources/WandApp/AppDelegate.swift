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
    private var mainWindow: MainWindowController?
    private var refreshTimer: Timer?
    /// When the bundle was replaced, launchd may refuse to spawn the daemon it registered earlier
    /// (exit 78), or keep running the old helper. One automatic re-registration per launch repairs that.
    private var helperMissingSince: Date?
    private var autoReregistered = false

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
            self.siriItem.title = holding ? "Siri 键：按下，正在听写" : "Siri 键：未按下"
        }
        hold.shouldSendHotkey = { [weak self] in !(self?.soundCheckActive ?? false) }
        buttons.onButtonsChanged = { [weak self] pressed in
            guard let self else { return }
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

        if DaemonService.status != .enabled { DaemonService.register() }
        Accessibility.requestIfNeeded()

        // The record switch turns itself off when the user leaves Wand: the microphone is not kept
        // open in the background, and Siri goes back to normal dictation.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.micTester.setArmed(false) }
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
        menu.addItem(withTitle: "打开 Wand…", action: #selector(showMainWindow), keyEquivalent: "o").target = self
        menu.addItem(.separator())
        for item in [remoteItem, daemonItem, siriItem] {
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "重新注册后台服务", action: #selector(reregisterDaemon), keyEquivalent: "").target = self
        menu.addItem(withTitle: "打开日志文件夹", action: #selector(openLogs), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Wand", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private func refresh() {
        state.remoteConnected = buttons.isConnected
        state.accessibilityTrusted = Accessibility.isTrusted
        remoteItem.title = buttons.isConnected ? "遥控器：已连接" : "遥控器：未连接"

        let status = HelperStatus.load()
        let alive = status?.helperAlive ?? false
        state.helperRunning = alive
        state.helperApproved = alive || DaemonService.status == .enabled
        state.driverInstalled = alive && (status?.driverInstalled ?? false)
        if alive {
            helperMissingSince = nil
            daemonItem.title = "后台服务：运行中"
            state.helperDetail = "运行中。"
            if !autoReregistered, status?.isOutdated == true {
                autoReregistered = true
                AppLog.write("running helper differs from bundled helper; re-registering")
                DaemonService.reregister()
            }
        } else if DaemonService.status == .enabled {
            daemonItem.title = "后台服务：正在启动"
            state.helperDetail = "已允许，正在启动…"
            helperMissingSince = helperMissingSince ?? Date()
            if !autoReregistered, Date().timeIntervalSince(helperMissingSince!) > 8 {
                autoReregistered = true
                AppLog.write("helper enabled but not running for 8 s; re-registering")
                DaemonService.reregister()
            }
        } else {
            daemonItem.title = "后台服务：" + DaemonService.statusText
            state.helperDetail = "Wand 用它读取遥控器的语音并安装 “Wand” 麦克风。在“登录项与扩展”里允许 Wand（需要输入一次密码）。"
            DaemonService.registerIfNeeded()
        }
        if !hold.isHolding { siriItem.title = "Siri 键：未按下" }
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
                                openAccessibility: { Accessibility.requestIfNeeded(); Accessibility.openSettings() })
            mainWindow = MainWindowController(rootView: view)
        }
        mainWindow?.show()
    }

    @objc private func reregisterDaemon() { DaemonService.reregister(); refresh() }

    @objc private func openLogs() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Wand")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
