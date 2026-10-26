import CoreGraphics
import Foundation

/// Key held down together with Siri, for the dictation app's push-to-talk shortcut. Posted as
/// flagsChanged events, which Wispr Flow accepts (verified with fn on 2026-10-25). Requires
/// Accessibility. `none` sends nothing: holding Siri then only opens the remote's microphone.
enum Hotkey: String, CaseIterable {
    case none, fn, rightOption, rightCommand, rightControl

    static let defaultsKey = "hotkey"

    static var selected: Hotkey {
        get { Hotkey(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .fn }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    var title: String {
        switch self {
        case .none: return L("Send nothing")
        case .fn: return "fn"
        case .rightOption: return L("Right Option")
        case .rightCommand: return L("Right Command")
        case .rightControl: return L("Right Control")
        }
    }

    var shortTitle: String {
        switch self {
        case .none: return ""
        case .fn: return "fn"
        case .rightOption: return L("Right ⌥")
        case .rightCommand: return L("Right ⌘")
        case .rightControl: return L("Right ⌃")
        }
    }

    private var keyCode: CGKeyCode? {
        switch self {
        case .none: return nil
        case .fn: return 63
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        }
    }

    private var flag: CGEventFlags {
        switch self {
        case .none: return []
        case .fn: return .maskSecondaryFn
        case .rightOption: return .maskAlternate
        case .rightCommand: return .maskCommand
        case .rightControl: return .maskControl
        }
    }

    func post(down: Bool) {
        guard let keyCode else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        event.type = .flagsChanged
        event.flags = down ? flag : []
        event.post(tap: .cghidEventTap)
    }
}

/// What Siri holds down while pressed: a preset modifier (or nothing), or a recorded shortcut.
/// Stored under `Hotkey.defaultsKey` as the preset's raw value or the shortcut's encoding.
enum SiriHold: Equatable {
    case preset(Hotkey)
    case custom(Shortcut)

    init(encoded: String) {
        if let hotkey = Hotkey(rawValue: encoded) { self = .preset(hotkey) }
        else if let shortcut = Shortcut(encoded: encoded) { self = .custom(shortcut) }
        else { self = .preset(.fn) }
    }

    static var selected: SiriHold {
        SiriHold(encoded: UserDefaults.standard.string(forKey: Hotkey.defaultsKey) ?? Hotkey.fn.rawValue)
    }

    var isNone: Bool { self == .preset(.none) }

    var shortTitle: String {
        switch self {
        case .preset(let hotkey): return hotkey.shortTitle
        case .custom(let shortcut): return shortcut.title
        }
    }

    var keycaps: [String] {
        switch self {
        case .preset(let hotkey): return hotkey == .none ? [] : [hotkey.shortTitle]
        case .custom(let shortcut): return shortcut.keycaps
        }
    }

    func post(down: Bool) {
        switch self {
        case .preset(let hotkey): hotkey.post(down: down)
        case .custom(let shortcut): shortcut.post(down: down)
        }
    }
}
