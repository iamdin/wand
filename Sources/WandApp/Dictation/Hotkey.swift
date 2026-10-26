import CoreGraphics
import Foundation

/// Modifier the dictation app listens for. Posted as flagsChanged events, which Wispr Flow accepts
/// (verified with fn on 2026-10-25). Requires Accessibility.
enum Hotkey: String, CaseIterable {
    case fn, rightOption, rightCommand, rightControl

    static let defaultsKey = "hotkey"

    static var selected: Hotkey {
        get { Hotkey(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .fn }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    var title: String {
        switch self {
        case .fn: return "fn（Wispr Flow 默认）"
        case .rightOption: return "右 Option"
        case .rightCommand: return "右 Command"
        case .rightControl: return "右 Control"
        }
    }

    var shortTitle: String {
        switch self {
        case .fn: return "fn"
        case .rightOption: return "右⌥"
        case .rightCommand: return "右⌘"
        case .rightControl: return "右⌃"
        }
    }

    private var keyCode: CGKeyCode {
        switch self {
        case .fn: return 63
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        }
    }

    private var flag: CGEventFlags {
        switch self {
        case .fn: return .maskSecondaryFn
        case .rightOption: return .maskAlternate
        case .rightCommand: return .maskCommand
        case .rightControl: return .maskControl
        }
    }

    func post(down: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        event.type = .flagsChanged
        event.flags = down ? flag : []
        event.post(tap: .cghidEventTap)
    }
}
