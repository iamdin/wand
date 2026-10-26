import AppKit
import CoreGraphics

/// Stops macOS from also acting on the remote's media buttons (volume, mute, play/pause, power) when
/// the user has mapped them. The system sends these as NX_SYSDEFINED media-key events; one that
/// arrives within 250 ms of the matching remote button edge is swallowed. Keys left unmapped keep
/// their system behaviour. Requires Accessibility (verified approach, 2026-10-25).
final class MediaKeySuppressor {
    /// Remote key → NX_KEYTYPE_* code of the media key macOS generates for it.
    private static let mediaCodes: [RemoteKey: Int] = [
        .volumeUp: 0,      // NX_KEYTYPE_SOUND_UP
        .volumeDown: 1,    // NX_KEYTYPE_SOUND_DOWN
        .power: 6,         // NX_POWER_KEY
        .mute: 7,          // NX_KEYTYPE_MUTE
        .playPause: 16,    // NX_KEYTYPE_PLAY
    ]
    private static let window: TimeInterval = 0.25

    /// Asked per event: should this remote key's system action be swallowed right now?
    var shouldSuppress: (RemoteKey) -> Bool = { _ in false }

    private var lastEdge: [Int: Date] = [:]
    private var tap: CFMachPort?

    /// Call on every remote button change so media events can be matched to it.
    func noteEdges(_ changed: RemoteButton) {
        let now = Date()
        for (key, code) in Self.mediaCodes where changed.contains(key.button) { lastEdge[code] = now }
    }

    /// Installs the event tap; returns false without Accessibility. Safe to call repeatedly.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        defer { AppLog.write("media key tap \(tap != nil ? "installed" : "unavailable (no Accessibility?)")") }
        let mask = CGEventMask(1 << 14)   // NX_SYSDEFINED
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<MediaKeySuppressor>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            return me.handle(event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: context) else { return false }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// True when the event should be swallowed.
    private func handle(_ event: CGEvent) -> Bool {
        guard let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return false }   // media keys
        let code = (ns.data1 & 0xFFFF0000) >> 16
        let isDown = (ns.data1 & 0xFF00) >> 8 == 0x0A
        guard let edge = lastEdge[code], Date().timeIntervalSince(edge) < Self.window,
              let key = Self.mediaCodes.first(where: { $0.value == code })?.key else {
            if isDown { AppLog.write("media key \(code) passed (no recent remote edge)") }
            return false
        }
        let suppress = shouldSuppress(key)
        if isDown { AppLog.write("media key \(code) for \(key.rawValue): \(suppress ? "blocked" : "passed")") }
        return suppress
    }
}
