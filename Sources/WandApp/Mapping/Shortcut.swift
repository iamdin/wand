import AppKit
import CoreGraphics

/// A keyboard shortcut recorded by the user: one key plus modifiers (⌘K, ⌥Space, ⌘⇧↩), or a single
/// modifier key on its own (right ⌥, left ⌘, fn).
struct Shortcut: Codable, Equatable {
    var keyCode: UInt16
    /// Device-independent modifier bits (same layout in NSEvent.ModifierFlags and CGEventFlags).
    var modifiers: UInt64
    /// What the key itself is called, captured when recording ("K", "Space", "↩").
    var keyLabel: String

    static let modifierMask: UInt64 = CGEventFlags.maskCommand.rawValue | CGEventFlags.maskAlternate.rawValue
        | CGEventFlags.maskControl.rawValue | CGEventFlags.maskShift.rawValue

    /// Modifier keys that can be a shortcut on their own, with the flag they set.
    static let modifierKeys: [UInt16: (label: String, flag: CGEventFlags)] = [
        55: (L("Left ⌘"), .maskCommand), 54: (L("Right ⌘"), .maskCommand),
        58: (L("Left ⌥"), .maskAlternate), 61: (L("Right ⌥"), .maskAlternate),
        59: (L("Left ⌃"), .maskControl), 62: (L("Right ⌃"), .maskControl),
        56: (L("Left ⇧"), .maskShift), 60: (L("Right ⇧"), .maskShift),
        63: ("fn", .maskSecondaryFn),
    ]

    var isModifierOnly: Bool { Self.modifierKeys[keyCode] != nil }

    var title: String {
        if let modifier = Self.modifierKeys[keyCode] { return modifier.label }
        let flags = CGEventFlags(rawValue: modifiers)
        var text = ""
        if flags.contains(.maskControl) { text += "⌃" }
        if flags.contains(.maskAlternate) { text += "⌥" }
        if flags.contains(.maskShift) { text += "⇧" }
        if flags.contains(.maskCommand) { text += "⌘" }
        return text + displayLabel
    }

    /// Known keys are named from the table, so older saved labels pick up naming changes.
    var displayLabel: String { Self.namedKeys[keyCode] ?? keyLabel }

    /// One keycap per modifier, then the key (⌘ ⇧ K), for the callouts.
    var keycaps: [String] {
        if let modifier = Self.modifierKeys[keyCode] { return [modifier.label] }
        let flags = CGEventFlags(rawValue: modifiers)
        var caps: [String] = []
        if flags.contains(.maskControl) { caps.append("⌃") }
        if flags.contains(.maskAlternate) { caps.append("⌥") }
        if flags.contains(.maskShift) { caps.append("⇧") }
        if flags.contains(.maskCommand) { caps.append("⌘") }
        return caps + [displayLabel]
    }

    /// Key down / key up as a keyboard would send them. Requires Accessibility.
    /// Modifier keys pressed around the main key, in press order.
    private static let modifierPressOrder: [(flag: CGEventFlags, keyCode: CGKeyCode)] = [
        (.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56), (.maskCommand, 55),
    ]

    /// Key down / key up as a keyboard would send them: modifiers go down first and come up last,
    /// as separate events, so system shortcuts such as ⌘Tab (app switcher) respond. Requires
    /// Accessibility.
    func post(down: Bool, autorepeat: Bool = false) {
        let source = CGEventSource(stateID: .hidSystemState)
        if let modifier = Self.modifierKeys[keyCode] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
            event.type = .flagsChanged
            event.flags = down ? modifier.flag : []
            event.post(tap: .cghidEventTap)
            return
        }
        let flags = CGEventFlags(rawValue: modifiers)
        let held = Self.modifierPressOrder.filter { flags.contains($0.flag) }
        func modifierEvent(_ keyCode: CGKeyCode, _ active: CGEventFlags) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) else { return }
            event.type = .flagsChanged
            event.flags = active
            event.post(tap: .cghidEventTap)
        }
        if down, !autorepeat {
            var active: CGEventFlags = []
            for m in held { active.insert(m.flag); modifierEvent(m.keyCode, active) }
        }
        if let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) {
            event.flags = flags
            if autorepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            event.post(tap: .cghidEventTap)
        }
        if !down {
            var active = flags.intersection(CGEventFlags(rawValue: Self.modifierMask))
            for m in held.reversed() { active.remove(m.flag); modifierEvent(m.keyCode, active) }
        }
    }


    /// Stored as "sc:" + base64(JSON) next to the preset raw values in user defaults.
    var encoded: String { "sc:" + ((try? JSONEncoder().encode(self))?.base64EncodedString() ?? "") }

    init(keyCode: UInt16, modifiers: UInt64, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.modifierMask
        self.keyLabel = keyLabel
    }

    init?(encoded: String) {
        guard encoded.hasPrefix("sc:"), let data = Data(base64Encoded: String(encoded.dropFirst(3))),
              let value = try? JSONDecoder().decode(Shortcut.self, from: data) else { return nil }
        self = value
    }

    /// Builds a shortcut from a key-down event while recording.
    init(event: NSEvent) {
        let flags = UInt64(event.modifierFlags.rawValue)
        self.init(keyCode: event.keyCode, modifiers: flags, keyLabel: Self.label(for: event))
    }

    private static let namedKeys: [UInt16: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 49: L("Space"), 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "home", 119: "end", 116: "page up", 121: "page down",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    private static func label(for event: NSEvent) -> String {
        if let name = namedKeys[event.keyCode] { return name }
        let characters = event.charactersIgnoringModifiers ?? ""
        return characters.isEmpty ? "#\(event.keyCode)" : characters.uppercased()
    }
}

/// What a remote button sends: nothing, one of the presets, or a recorded shortcut.
enum KeyBinding: Equatable {
    case preset(KeyAction)
    case custom(Shortcut)

    static let none = KeyBinding.preset(.none)

    var isNone: Bool { self == .none }

    var title: String {
        switch self {
        case .preset(let action): return action.title
        case .custom(let shortcut): return shortcut.title
        }
    }

    var keycaps: [String] {
        switch self {
        case .preset(let action): return action.keycaps
        case .custom(let shortcut): return shortcut.keycaps
        }
    }

    var encoded: String {
        switch self {
        case .preset(let action): return action.rawValue
        case .custom(let shortcut): return shortcut.encoded
        }
    }

    init?(encoded: String) {
        if let action = KeyAction(rawValue: encoded) { self = .preset(action) }
        else if let shortcut = Shortcut(encoded: encoded) { self = .custom(shortcut) }
        else { return nil }
    }

    /// Held keys repeat like a keyboard; a lone modifier (fn, ⌘) does not.
    var repeats: Bool {
        switch self {
        case .preset(let action): return action != .none
        case .custom(let shortcut): return !shortcut.isModifierOnly
        }
    }

    func post(down: Bool, autorepeat: Bool = false) {
        switch self {
        case .preset(let action): action.post(down: down, autorepeat: autorepeat)
        case .custom(let shortcut): shortcut.post(down: down, autorepeat: autorepeat)
        }
    }
}
