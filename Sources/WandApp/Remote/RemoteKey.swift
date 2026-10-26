import Foundation

/// The physical buttons of the A2854, as the window and the key mappings refer to them.
enum RemoteKey: String, CaseIterable, Identifiable {
    case power, up, down, left, right, select, back, tv, playPause, volumeUp, volumeDown, mute, siri

    enum Role {
        /// Free to map to a keyboard key.
        case mappable
        /// Mappable, but macOS still performs its own volume / media action as well.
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
        case .power: return "电源"
        case .up: return "触控环 · 上"
        case .down: return "触控环 · 下"
        case .left: return "触控环 · 左"
        case .right: return "触控环 · 右"
        case .select: return "确认（触控板中心）"
        case .back: return "返回"
        case .tv: return "TV"
        case .playPause: return "播放 / 暂停"
        case .volumeUp: return "音量 +"
        case .volumeDown: return "音量 −"
        case .mute: return "静音"
        case .siri: return "Siri"
        }
    }

    /// Name used on callout labels.
    var shortTitle: String {
        switch self {
        case .up: return "上"
        case .down: return "下"
        case .left: return "左"
        case .right: return "右"
        case .select: return "确认"
        case .playPause: return "播放"
        case .volumeUp: return "音量+"
        case .volumeDown: return "音量−"
        default: return title
        }
    }

    var role: Role {
        switch self {
        case .siri: return .dictation
        case .power: return .fixed
        case .playPause, .volumeUp, .volumeDown, .mute: return .systemMedia
        default: return .mappable
        }
    }
}
