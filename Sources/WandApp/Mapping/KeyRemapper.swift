import AppKit

/// Turns remote button edges into keyboard key down/up events according to `KeyMappings`.
/// The key that went down is the one released, even if the mapping changes in between.
final class KeyRemapper {
    private let mappings: KeyMappings
    private var held: [RemoteKey: KeyBinding] = [:]
    /// Synthetic key-downs do not auto-repeat, so held keys are repeated here at the user's
    /// keyboard repeat delay and rate (System Settings › Keyboard).
    private var repeatTimers: [RemoteKey: Timer] = [:]
    private var previous: RemoteButton = []
    /// While true no new key is sent (keys already down are still released). Used while the sound
    /// check is recording, so other apps cannot be triggered.
    var isSuspended: () -> Bool = { false }

    init(mappings: KeyMappings) { self.mappings = mappings }

    func update(_ pressed: RemoteButton) {
        let changed = pressed.symmetricDifference(previous)
        previous = pressed
        for key in RemoteKey.allCases where key.role == .mappable || key.role == .systemMedia {
            guard changed.contains(key.button) else { continue }
            if pressed.contains(key.button) {
                guard !isSuspended() else { continue }
                let binding = mappings.binding(for: key)
                guard !binding.isNone else { continue }
                held[key] = binding
                binding.post(down: true)
                AppLog.write("key \(key.rawValue) -> \(binding.title)")
                if binding.repeats { startRepeating(key, binding) }
            } else if let binding = held.removeValue(forKey: key) {
                repeatTimers.removeValue(forKey: key)?.invalidate()
                binding.post(down: false)
            }
        }
    }

    /// The remote disconnected mid-press: never leave a key stuck down.
    private func startRepeating(_ key: RemoteKey, _ binding: KeyBinding) {
        repeatTimers[key]?.invalidate()
        repeatTimers[key] = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatDelay, repeats: false) { [weak self] _ in
            guard let self, self.held[key] == binding else { return }
            self.repeatTimers[key] = Timer.scheduledTimer(withTimeInterval: NSEvent.keyRepeatInterval, repeats: true) { [weak self] timer in
                guard let self, self.held[key] == binding else { timer.invalidate(); return }
                binding.post(down: true, autorepeat: true)
            }
        }
    }

    func releaseAll() {
        repeatTimers.values.forEach { $0.invalidate() }
        repeatTimers.removeAll()
        held.values.forEach { $0.post(down: false) }
        held.removeAll()
        previous = []
    }
}

