import Foundation

/// Holds the selected hotkey for as long as Siri is held; a safety timer releases it if the
/// release edge is ever lost (e.g. the remote goes out of range mid-press).
final class DictationHold {
    static let maxHoldSeconds: TimeInterval = 120
    private var held: SiriHold?
    private var timer: Timer?
    var onChange: ((Bool) -> Void)?
    /// Asked at each press; false while the sound check is recording, so the dictation app is not
    /// triggered at the same time.
    var shouldSendHotkey: () -> Bool = { true }
    private var sent = false

    var isHolding: Bool { held != nil }

    func siri(pressed: Bool) {
        if pressed {
            guard held == nil else { return }
            let key = SiriHold.selected
            sent = shouldSendHotkey()
            if sent { key.post(down: true) }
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
        if sent { key.post(down: false) }
        sent = false
        held = nil
        onChange?(false)
    }
}
