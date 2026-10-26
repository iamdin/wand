import Foundation

/// Remote button → keyboard key, persisted in user defaults as `{remoteKey: keyAction}`.
final class KeyMappings: ObservableObject {
    static let defaultsKey = "keyMappings"
    static let defaults: [RemoteKey: KeyAction] = [.select: .returnKey]

    @Published private(set) var actions: [RemoteKey: KeyAction]
    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        if let saved = store.dictionary(forKey: Self.defaultsKey) as? [String: String] {
            actions = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
                guard let key = RemoteKey(rawValue: key), let action = KeyAction(rawValue: value) else { return nil }
                return (key, action)
            })
        } else {
            actions = Self.migrateReturnButtonSetting(store)
            save()
        }
    }

    func action(for key: RemoteKey) -> KeyAction { actions[key] ?? .none }

    func set(_ action: KeyAction, for key: RemoteKey) {
        actions[key] = action == .none ? nil : action
        save()
    }

    func reset() {
        actions = Self.defaults
        save()
    }

    private func save() {
        store.set(Dictionary(uniqueKeysWithValues: actions.map { ($0.key.rawValue, $0.value.rawValue) }),
                  forKey: Self.defaultsKey)
    }

    /// Version 1 stored only which button sent Return ("select", "tv" or "none").
    private static func migrateReturnButtonSetting(_ store: UserDefaults) -> [RemoteKey: KeyAction] {
        defer { store.removeObject(forKey: "returnButton") }
        switch store.string(forKey: "returnButton") {
        case "tv": return [.tv: .returnKey]
        case "none": return [:]
        default: return defaults
        }
    }
}
