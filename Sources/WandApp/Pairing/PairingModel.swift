import Foundation

/// SwiftUI-facing wrapper around `RemotePairing`.
final class PairingModel: ObservableObject {
    @Published private(set) var state: RemotePairing.State = .idle
    private let pairing = RemotePairing()

    init() {
        pairing.onStateChange = { [weak self] in self?.state = $0 }
    }

    var isBusy: Bool {
        switch state {
        case .scanning, .connecting, .reading: return true
        default: return false
        }
    }

    func start() { pairing.start() }
    func cancel() { pairing.cancel() }

    func message(remoteConnected: Bool) -> String {
        switch state {
        case .idle:
            return remoteConnected
                ? "遥控器已连接。"
                : "1. 把遥控器放在 Mac 旁边。\n2. 同时按住 返回 和 音量 + 约 5 秒，直到指示灯闪烁。\n3. 点击“开始配对”。不需要进系统设置。"
        case .bluetoothOff: return "Mac 的蓝牙已关闭，请先打开蓝牙。"
        case .unauthorized: return "没有蓝牙权限：系统设置 › 隐私与安全性 › 蓝牙 里允许 Wand。"
        case .scanning: return "正在寻找处于配对模式的遥控器…（最长 3 分钟）"
        case .connecting: return "找到遥控器，正在连接…"
        case .reading: return "正在配对…"
        case .bonded:
            return remoteConnected ? "配对完成，遥控器已连接。" : "已配对，等待系统识别按键…按一下遥控器任意键。"
        case .failed(let message): return message
        }
    }
}
