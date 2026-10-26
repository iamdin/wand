import Foundation

/// Remote button → what it sends (a preset key or a recorded shortcut), persisted in user defaults
/// as `{remoteKey: encoded binding}`.
final class KeyMappings: ObservableObject {
    static let defaultsKey = "keyMappings"
    static let defaults: [RemoteKey: KeyBinding] = [.select: .preset(.returnKey)]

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
