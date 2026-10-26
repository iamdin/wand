import CoreGraphics

/// The keyboard key a remote button can send. Deliberately small for now; richer actions
/// (shortcuts, apps) come later.
enum KeyAction: String, CaseIterable, Identifiable {
    case none, returnKey, escape, space, tab, delete, upArrow, downArrow, leftArrow, rightArrow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "不映射"
        case .returnKey: return "回车 ↩"
        case .escape: return "Esc"
        case .space: return "空格"
        case .tab: return "Tab ⇥"
        case .delete: return "删除 ⌫"
        case .upArrow: return "方向键 ↑"
        case .downArrow: return "方向键 ↓"
        case .leftArrow: return "方向键 ←"
        case .rightArrow: return "方向键 →"
        }
    }

    /// Short label drawn on the remote next to a mapped button.
    var badge: String {
        switch self {
        case .none: return ""
        case .returnKey: return "↩"
        case .escape: return "esc"
        case .space: return "␣"
        case .tab: return "⇥"
        case .delete: return "⌫"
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
    func post(down: Bool) {
        guard let keyCode,
              let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                                  virtualKey: keyCode, keyDown: down) else { return }
        event.post(tap: .cghidEventTap)
    }
}
