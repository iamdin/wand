import Foundation

/// Holds the selected hotkey for as long as Siri is held; a safety timer releases it if the
/// release edge is ever lost (e.g. the remote goes out of range mid-press).
final class DictationHold {
    static let maxHoldSeconds: TimeInterval = 120
    private var held: Hotkey?
    private var timer: Timer?
    var onChange: ((Bool) -> Void)?

    var isHolding: Bool { held != nil }

    func siri(pressed: Bool) {
        if pressed {
            guard held == nil else { return }
            let key = Hotkey.selected
            key.post(down: true)
            held = key
            timer = Timer.scheduledTimer(withTimeInterval: Self.maxHoldSeconds, repeats: false) { [weak self] _ in
                AppLog.write("hotkey released by safety timer")
                self?.release()
            }
            onChange?(true)
        } else {
            release()
        }
    }

    func release() {
        timer?.invalidate()
        timer = nil
        guard let key = held else { return }
        key.post(down: false)
        held = nil
        onChange?(false)
    }
}
