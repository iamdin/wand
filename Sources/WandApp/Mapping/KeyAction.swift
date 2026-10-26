import CoreGraphics

/// The keyboard key a remote button can send. Deliberately small for now; richer actions
/// (shortcuts, apps) come later.
enum KeyAction: String, CaseIterable, Identifiable {
    case none, returnKey, escape, space, tab, delete, upArrow, downArrow, leftArrow, rightArrow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return L("No mapping")
        case .returnKey: return L("Return ↩")
        case .escape: return "Esc"
        case .space: return L("Space")
        case .tab: return "Tab ⇥"
        case .delete: return L("Delete ⌫")
        case .upArrow: return L("Arrow ↑")
        case .downArrow: return L("Arrow ↓")
        case .leftArrow: return L("Arrow ←")
        case .rightArrow: return L("Arrow →")
        }
    }

    /// How the key looks on a keyboard, for the keycap callouts.
    var keycaps: [String] {
        switch self {
        case .none: return []
        case .returnKey: return ["↩"]
        case .escape: return ["esc"]
        case .space: return ["space"]
        case .tab: return ["⇥"]
        case .delete: return ["⌫"]
        case .upArrow: return ["↑"]
        case .downArrow: return ["↓"]
        case .leftArrow: return ["←"]
        case .rightArrow: return ["→"]
        }
    }

    /// Compact label for the preset pills.
    var shortTitle: String {
        switch self {
        case .none: return L("No mapping")
        case .returnKey: return L("↩ Return")
        case .escape: return "⎋ Esc"
        case .space: return L("Space")
        case .tab: return "⇥ Tab"
        case .delete: return L("⌫ Delete")
        case .upArrow: return "↑"
        case .downArrow: return "↓"
        case .leftArrow: return "←"
        case .rightArrow: return "→"
        }
    }

    private var keyCode: CGKeyCode? {
        switch self {
        case .none: return nil
        case .returnKey: return 36
        case .escape: return 53
        case .space: return 49
        case .tab: return 48
        case .delete: return 51
        case .upArrow: return 126
        case .downArrow: return 125
        case .leftArrow: return 123
        case .rightArrow: return 124
        }
    }

    /// Posts the key at the HID level, as a keyboard would. Requires Accessibility.
    func post(down: Bool, autorepeat: Bool = false) {
        guard let keyCode,
              let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                                  virtualKey: keyCode, keyDown: down) else { return }
        if autorepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        event.post(tap: .cghidEventTap)
    }
}
