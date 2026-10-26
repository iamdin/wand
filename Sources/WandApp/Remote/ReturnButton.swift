import CoreGraphics
import Foundation

/// Which remote button taps the Return key after dictation. Requires Accessibility.
enum ReturnButton: String, CaseIterable {
    case select, tv, none

    static let defaultsKey = "returnButton"

    static var selected: ReturnButton {
        get { ReturnButton(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .select }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    var title: String {
        switch self {
        case .select: return "确认键（中心）"
        case .tv: return "TV 键"
        case .none: return "关闭"
        }
    }

    var button: RemoteButton? {
        switch self {
        case .select: return .select
        case .tv: return .tv
        case .none: return nil
        }
    }

    private static let returnKeyCode: CGKeyCode = 36   // kVK_Return

    /// Posts a Return key down/up pair to the HID event tap, as a keyboard would.
    static func tapReturn() {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: returnKeyCode, keyDown: down) else { continue }
            event.post(tap: .cghidEventTap)
        }
    }
}
