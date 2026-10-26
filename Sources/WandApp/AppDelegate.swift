import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let buttons = RemoteButtons()
    private let hold = DictationHold()
    private var pairingWindow: PairingWindowController?
    private var refreshTimer: Timer?
    /// When the bundle was replaced (ad-hoc signature changed), launchd refuses to spawn the daemon
    /// it registered earlier (exit 78). One automatic re-registration per launch repairs that.
    private var helperMissingSince: Date?
    private var autoReregistered = false

    private let remoteItem = NSMenuItem()
    private let daemonItem = NSMenuItem()
    private let voiceItem = NSMenuItem()
    private let driverItem = NSMenuItem()
    private let accessibilityItem = NSMenuItem()
    private let siriItem = NSMenuItem()
    private let hotkeyItem = NSMenuItem()
    private let returnItem = NSMenuItem()
    private var previousButtons: RemoteButton = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.write("launch version=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "?") accessibility=\(Accessibility.isTrusted)")
        setIcon(dictating: false)
        buildMenu()

        hold.onChange = { [weak self] holding in
            self?.setIcon(dictating: holding)
            self?.siriItem.title = holding ? "Siri 键：按下，正在听写" : "Siri 键：未按下"
        }
        buttons.onButtonsChanged = { [weak self] pressed in
            guard let self else { return }
            self.hold.siri(pressed: pressed.contains(.siri))
            let newlyPressed = pressed.subtracting(self.previousButtons)
            self.previousButtons = pressed
            if let button = ReturnButton.selected.button, newlyPressed.contains(button) {
                AppLog.write("return key from remote button accessibility=\(Accessibility.isTrusted)")
                ReturnButton.tapReturn()
            }
        }
        buttons.onConnectionChanged = { [weak self] connected in
            if !connected { self?.hold.release() }
            self?.refresh()
        }
        buttons.start()

        if DaemonService.status != .enabled { DaemonService.register() }
        Accessibility.requestIfNeeded()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()

        // First run without a paired remote: open the pairing guide once the HID scan has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.buttons.isConnected, !UserDefaults.standard.bool(forKey: "pairingShown") else { return }
            UserDefaults.standard.set(true, forKey: "pairingShown")
            self.showPairing()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hold.release()
    }

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        for item in [remoteItem, daemonItem, voiceItem, driverItem, accessibilityItem, siriItem] {
            item.isEnabled = false
            menu.addItem(item)
        }
        accessibilityItem.isEnabled = true
        accessibilityItem.target = self
        accessibilityItem.action = #selector(openAccessibility)
        menu.addItem(.separator())

        menu.addItem(withTitle: "配对遥控器…", action: #selector(showPairing), keyEquivalent: "p").target = self
        let hotkeyMenu = NSMenu()
        for key in Hotkey.allCases {
            let item = NSMenuItem(title: key.title, action: #selector(chooseHotkey(_:)), keyEquivalent: "")
            item.representedObject = key.rawValue
            item.target = self
            hotkeyMenu.addItem(item)
        }
        hotkeyItem.submenu = hotkeyMenu
        menu.addItem(hotkeyItem)
        let returnMenu = NSMenu()
        for choice in ReturnButton.allCases {
            let item = NSMenuItem(title: choice.title, action: #selector(chooseReturnButton(_:)), keyEquivalent: "")
            item.representedObject = choice.rawValue
            item.target = self
            returnMenu.addItem(item)
        }
        returnItem.submenu = returnMenu
        menu.addItem(returnItem)
        let hint = NSMenuItem(title: "在听写软件里把麦克风选为 “Wand”", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())

        menu.addItem(withTitle: "重新注册后台服务", action: #selector(reregisterDaemon), keyEquivalent: "").target = self
        menu.addItem(withTitle: "注销后台服务", action: #selector(unregisterDaemon), keyEquivalent: "").target = self
        menu.addItem(withTitle: "打开日志文件夹", action: #selector(openLogs), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        refreshHotkeyMenu()
    }

    private func refresh() {
        remoteItem.title = buttons.isConnected ? "遥控器：已连接" : "遥控器：未连接（菜单里“配对遥控器…”）"
        let status = HelperStatus.load()
        let alive = status?.helperAlive ?? false
        if alive {
            helperMissingSince = nil
            daemonItem.title = "后台服务：运行中"
            // launchd keeps running the helper it loaded; after an upgrade, swap it once.
            if !autoReregistered, status?.isOutdated == true {
                autoReregistered = true
                AppLog.write("running helper differs from bundled helper; re-registering")
                DaemonService.reregister()
            }
        } else if DaemonService.status == .enabled {
            // launchd still holds a registration from an older bundle, or the helper crashed on start.
            daemonItem.title = "后台服务：已启用但未运行（正在重新注册）"
            helperMissingSince = helperMissingSince ?? Date()
            if !autoReregistered, Date().timeIntervalSince(helperMissingSince!) > 8 {
                autoReregistered = true
                AppLog.write("helper enabled but not running for 8 s; re-registering")
                DaemonService.reregister()
            }
        } else {
            daemonItem.title = "后台服务：" + DaemonService.statusText
            DaemonService.registerIfNeeded()
        }
        if let status, alive {
            let frames = status.voiceFramesTotal ?? 0
            voiceItem.title = "语音链路：" + ((status.hciConnected ?? false) ? "已连接" : "未连接") + "，累计 \(frames) 帧"
            driverItem.title = "虚拟麦克风：" + ((status.driverInstalled ?? false) ? "已安装" : "未安装")
        } else {
            voiceItem.title = "语音链路：等待后台服务"
            driverItem.title = "虚拟麦克风：等待后台服务"
        }
        accessibilityItem.title = Accessibility.isTrusted ? "辅助功能权限：已允许" : "辅助功能权限：未允许（点击打开设置）"
        if !hold.isHolding { siriItem.title = "Siri 键：未按下" }
    }

    private func refreshHotkeyMenu() {
        hotkeyItem.title = "按住 Siri 时按住：\(Hotkey.selected.title)"
        hotkeyItem.submenu?.items.forEach { $0.state = $0.representedObject as? String == Hotkey.selected.rawValue ? .on : .off }
        returnItem.title = "按回车的遥控器键：\(ReturnButton.selected.title)"
        returnItem.submenu?.items.forEach { $0.state = $0.representedObject as? String == ReturnButton.selected.rawValue ? .on : .off }
    }

    private func setIcon(dictating: Bool) {
        let name = dictating ? "mic.fill" : "appletvremote.gen4"
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Wand")
    }

    // MARK: Actions

    @objc private func showPairing() {
        if pairingWindow == nil {
            pairingWindow = PairingWindowController(remoteConnected: { [weak self] in self?.buttons.isConnected ?? false })
        }
        pairingWindow?.show()
    }

    @objc private func chooseHotkey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let key = Hotkey(rawValue: raw) else { return }
        hold.release()
        Hotkey.selected = key
        refreshHotkeyMenu()
    }

    @objc private func chooseReturnButton(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let choice = ReturnButton(rawValue: raw) else { return }
        ReturnButton.selected = choice
        refreshHotkeyMenu()
    }

    @objc private func openAccessibility() {
        Accessibility.requestIfNeeded()
        Accessibility.openSettings()
    }

    @objc private func reregisterDaemon() { DaemonService.reregister(); refresh() }
    @objc private func unregisterDaemon() { DaemonService.unregister(); refresh() }

    @objc private func openLogs() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Wand")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}
