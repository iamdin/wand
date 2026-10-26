import Foundation

/// Turns remote button edges into keyboard key down/up events according to `KeyMappings`.
/// The key that went down is the one released, even if the mapping changes in between.
final class KeyRemapper {
    private let mappings: KeyMappings
    private var held: [RemoteKey: KeyAction] = [:]
    private var previous: RemoteButton = []

    init(mappings: KeyMappings) { self.mappings = mappings }

    func update(_ pressed: RemoteButton) {
        let changed = pressed.symmetricDifference(previous)
        previous = pressed
        for key in RemoteKey.allCases where key.role == .mappable || key.role == .systemMedia {
            guard changed.contains(key.button) else { continue }
            if pressed.contains(key.button) {
                let action = mappings.action(for: key)
                guard action != .none else { continue }
                held[key] = action
                action.post(down: true)
            } else if let action = held.removeValue(forKey: key) {
                action.post(down: false)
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
