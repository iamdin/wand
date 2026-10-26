import Foundation

/// Turns remote button edges into keyboard key down/up events according to `KeyMappings`.
/// The key that went down is the one released, even if the mapping changes in between.
final class KeyRemapper {
    private let mappings: KeyMappings
    private var held: [RemoteKey: KeyBinding] = [:]
    private var previous: RemoteButton = []

    init(mappings: KeyMappings) { self.mappings = mappings }

    func update(_ pressed: RemoteButton) {
        let changed = pressed.symmetricDifference(previous)
        previous = pressed
        for key in RemoteKey.allCases where key.role == .mappable || key.role == .systemMedia {
            guard changed.contains(key.button) else { continue }
            if pressed.contains(key.button) {
                let binding = mappings.binding(for: key)
                guard !binding.isNone else { continue }
                held[key] = binding
                binding.post(down: true)
            } else if let binding = held.removeValue(forKey: key) {
                binding.post(down: false)
            }
        }
    }

    /// The remote disconnected mid-press: never leave a key stuck down.
    func releaseAll() {
        held.values.forEach { $0.post(down: false) }
        held.removeAll()
        previous = []
    }
}
