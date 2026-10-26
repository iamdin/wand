import AppKit

/// Small guided window: instructions, live status, start/cancel. Success is declared when the
/// remote's HID interface shows up (`remoteConnected`), not when our GATT read finishes.
final class PairingWindowController: NSWindowController {
    private let pairing = RemotePairing()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let actionButton = NSButton(title: "开始搜索", target: nil, action: nil)
    private var remoteConnected: () -> Bool

    init(remoteConnected: @escaping () -> Bool) {
        self.remoteConnected = remoteConnected
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 250),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "配对 Siri Remote"
        window.center()
        super.init(window: window)
        buildContent()
        pairing.onStateChange = { [weak self] in self?.render($0) }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildContent() {
        let instructions = NSTextField(wrappingLabelWithString: """
        1. 遥控器放在 Mac 半米以内。
        2. 同时按住 返回（‹）和 音量加 约 5 秒，直到遥控器顶部指示灯闪烁，然后松开。
        3. 点击“开始搜索”。找到后会自动连接并完成配对，不需要进系统设置。
        """)
        instructions.font = .systemFont(ofSize: 13)
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        actionButton.target = self
        actionButton.action = #selector(primaryAction)
        actionButton.keyEquivalent = "\r"

        let statusRow = NSStackView(views: [spinner, statusLabel])
        statusRow.orientation = .horizontal
        statusRow.alignment = .firstBaseline
        let stack = NSStackView(views: [instructions, statusRow, actionButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        window!.contentView = stack
        render(.idle)
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func primaryAction() {
        switch pairing.state {
        case .scanning, .connecting, .reading: pairing.cancel()
        case .bonded: close()
        default: pairing.start()
        }
    }

    private func render(_ state: RemotePairing.State) {
        var busy = false
        switch state {
        case .idle:
            statusLabel.stringValue = remoteConnected() ? "遥控器已连接。可以再配对另一只，或关闭此窗口。" : "等待开始。"
            actionButton.title = "开始搜索"
        case .bluetoothOff:
            statusLabel.stringValue = "Mac 的蓝牙已关闭，请先打开蓝牙。"
            actionButton.title = "重试"
        case .unauthorized:
            statusLabel.stringValue = "没有蓝牙权限：系统设置 > 隐私与安全性 > 蓝牙 里允许 Wand。"
            actionButton.title = "重试"
        case .scanning:
            busy = true
            statusLabel.stringValue = "正在搜索处于配对模式的遥控器…（最长 3 分钟）"
            actionButton.title = "取消"
        case .connecting(let rssi):
            busy = true
            statusLabel.stringValue = "找到遥控器（信号 \(rssi) dBm），正在连接…"
            actionButton.title = "取消"
        case .reading:
            busy = true
            statusLabel.stringValue = "正在配对…"
            actionButton.title = "取消"
        case .bonded:
            statusLabel.stringValue = "配对完成。等待系统识别按键…"
            actionButton.title = "完成"
            pollRemoteConnected(attempts: 20)
        case .failed(let message):
            statusLabel.stringValue = message
            actionButton.title = "重试"
        }
        busy ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
    }

    private func pollRemoteConnected(attempts: Int) {
        if remoteConnected() {
            statusLabel.stringValue = "配对完成，遥控器已连接。现在可以按住 Siri 键说话了。"
            return
        }
        guard attempts > 0 else {
            statusLabel.stringValue = "已配对，但还没识别到按键。按一下遥控器任意键再试；仍然不行就重新配对。"
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.pollRemoteConnected(attempts: attempts - 1) }
    }
}
