import Foundation

/// Holds the selected hotkey for as long as Siri is held; a safety timer releases it if the
/// release edge is ever lost (e.g. the remote goes out of range mid-press). That release does
/// not count as the button coming up: a later report while Siri is still down must not press
/// again until a real release, or `release()` on disconnect/reset.
final class DictationHold {
    static let maxHoldSeconds: TimeInterval = 120
    /// Left at `maxHoldSeconds`. The input regression shortens it to exercise the safety path.
    var safetyInterval: TimeInterval = DictationHold.maxHoldSeconds
    private var held: SiriHold?
    private var timer: Timer?
    var onChange: ((Bool) -> Void)?
    /// Asked at each press; false while the sound check is recording, so the dictation app is not
    /// triggered at the same time.
    var shouldSendHotkey: () -> Bool = { true }
    private var sent = false
    /// Set on press until a real release report or `release()`. The safety timer drops the hotkey
    /// without clearing this, so the next report cannot start another press.
    private var physicallyHeld = false

    var isHolding: Bool { held != nil }

    func siri(pressed: Bool) {
        if pressed {
            guard !physicallyHeld else { return }
            physicallyHeld = true
            let key = SiriHold.selected
            sent = shouldSendHotkey()
            if sent { key.post(down: true) }
            held = key
            timer = InputScheduling.schedule(after: safetyInterval) { [weak self] _ in
                AppLog.write("hotkey released by safety timer")
                self?.dropHotkey()
            }
            onChange?(true)
        } else {
            release()
        }
    }

    func release() {
        physicallyHeld = false
        dropHotkey()
    }

    private func dropHotkey() {
        timer?.invalidate()
        timer = nil
        guard let key = held else { return }
        if sent { key.post(down: false) }
        sent = false
        held = nil
        onChange?(false)
    }
}
