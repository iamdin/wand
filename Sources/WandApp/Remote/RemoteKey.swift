import Foundation

/// The physical buttons of the A2854, as the window and the key mappings refer to them.
enum RemoteKey: String, CaseIterable, Identifiable {
    case power, up, down, left, right, select, back, tv, playPause, volumeUp, volumeDown, mute, siri

    enum Role {
        /// Free to map to a keyboard key.
        case mappable
        /// Mappable, but macOS may still perform its own action as well (volume, media, power).
        case systemMedia
        /// Hold-to-talk; drives the dictation hotkey.
        case dictation
        /// Not configurable.
        case fixed
    }

    var id: String { rawValue }

    var button: RemoteButton {
        switch self {
        case .power: return .power
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .select: return .select
        case .back: return .back
        case .tv: return .tv
        case .playPause: return .playPause
        case .volumeUp: return .volumeUp
        case .volumeDown: return .volumeDown
        case .mute: return .mute
        case .siri: return .siri
        }
    }

    var title: String {
        switch self {
        case .power: return L("Power")
        case .up: return L("Clickpad · Up")
        case .down: return L("Clickpad · Down")
        case .left: return L("Clickpad · Left")
        case .right: return L("Clickpad · Right")
        case .select: return L("Select (clickpad centre)")
        case .back: return L("Back")
        case .tv: return "TV"
        case .playPause: return L("Play / Pause")
        case .volumeUp: return L("Volume +")
        case .volumeDown: return L("Volume −")
        case .mute: return L("Mute")
        case .siri: return "Siri"
        }
    }

    /// Name used on callout labels.
    var shortTitle: String {
        switch self {
        case .up: return L("Up")
        case .down: return L("Down")
        case .left: return L("Left")
        case .right: return L("Right")
        case .select: return L("Select")
        case .playPause: return L("Play")
        case .volumeUp: return L("Vol +")
        case .volumeDown: return L("Vol −")
        default: return title
        }
    }

    var role: Role {
        switch self {
        case .siri: return .dictation
        case .power, .playPause, .volumeUp, .volumeDown, .mute: return .systemMedia
        default: return .mappable
        }
    }
}
