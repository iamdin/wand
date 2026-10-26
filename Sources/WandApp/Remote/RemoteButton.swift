import Foundation

/// Button bits of the A2854 consumer-control report (report ID 0xFB, 13-bit little-endian field),
/// Bit order follows the report descriptor (0x60, +, −, select, power, Siri, GD 0x86, mute, play, up,
/// right, down, left); TV and Back were swapped before 2026-10-26.
struct RemoteButton: OptionSet {
    let rawValue: UInt16
    static let tv         = RemoteButton(rawValue: 1 << 0)   // Consumer 0x60 (TV / Control Center)
    static let volumeUp   = RemoteButton(rawValue: 1 << 1)
    static let volumeDown = RemoteButton(rawValue: 1 << 2)
    static let select     = RemoteButton(rawValue: 1 << 3)
    static let power      = RemoteButton(rawValue: 1 << 4)
    static let siri       = RemoteButton(rawValue: 1 << 5)
    static let back       = RemoteButton(rawValue: 1 << 6)   // Generic Desktop 0x86 (Back / Menu)
    static let mute       = RemoteButton(rawValue: 1 << 7)
    static let playPause  = RemoteButton(rawValue: 1 << 8)
    static let up         = RemoteButton(rawValue: 1 << 9)
    static let right      = RemoteButton(rawValue: 1 << 10)
    static let down       = RemoteButton(rawValue: 1 << 11)
    static let left       = RemoteButton(rawValue: 1 << 12)
}
