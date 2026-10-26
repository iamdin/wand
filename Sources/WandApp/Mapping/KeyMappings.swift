import CoreGraphics
import Foundation

/// Remote button → what it sends (a preset key or a recorded shortcut), persisted in user defaults
/// as `{remoteKey: encoded binding}`.
final class KeyMappings: ObservableObject {
    static let defaultsKey = "keyMappings"
    /// Out of the box: send, delete, Esc, arrows, Tab / ⇧Tab to move focus forward / back (TV /
    /// mute), space and page up/down.
    /// Media buttons that are mapped have their system action suppressed.
    static let defaults: [RemoteKey: KeyBinding] = [
        .select: .preset(.returnKey),
        .back: .preset(.delete),
        .power: .preset(.escape),
        .up: .preset(.upArrow),
        .down: .preset(.downArrow),
        .left: .preset(.leftArrow),
        .right: .preset(.rightArrow),
        .tv: .preset(.tab),
        .playPause: .preset(.space),
        .volumeUp: .custom(Shortcut(keyCode: 116, modifiers: 0, keyLabel: "page up")),
        .volumeDown: .custom(Shortcut(keyCode: 121, modifiers: 0, keyLabel: "page down")),
        .mute: .custom(Shortcut(keyCode: 48, modifiers: CGEventFlags.maskShift.rawValue, keyLabel: "⇥")),
    ]

    @Published private(set) var bindings: [RemoteKey: KeyBinding]
    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        if let saved = store.dictionary(forKey: Self.defaultsKey) as? [String: String] {
            bindings = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
                guard let key = RemoteKey(rawValue: key), let binding = KeyBinding(encoded: value) else { return nil }
                return (key, binding)
            })
        } else {
            bindings = Self.migrateReturnButtonSetting(store)
            save()
        }
    }

    func binding(for key: RemoteKey) -> KeyBinding { bindings[key] ?? .none }

    func set(_ binding: KeyBinding, for key: RemoteKey) {
        bindings[key] = binding.isNone ? nil : binding
        save()
    }

    func reset() {
        bindings = Self.defaults
        save()
    }

    private func save() {
        store.set(Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value.encoded) }),
                  forKey: Self.defaultsKey)
    }

    /// Version 1 stored only which button sent Return ("select", "tv" or "none").
    private static func migrateReturnButtonSetting(_ store: UserDefaults) -> [RemoteKey: KeyBinding] {
        defer { store.removeObject(forKey: "returnButton") }
        switch store.string(forKey: "returnButton") {
        case "tv": return [.tv: .preset(.returnKey)]
        case "none": return [:]
        default: return defaults
        }
    }
}
