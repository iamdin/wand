import Foundation

/// One ATT Handle Value Notification (opcode 0x1B) received on an LE ACL connection.
public struct ATTNotification: Equatable {
    public let connectionHandle: UInt16
    public let attributeHandle: UInt16
    public let value: [UInt8]

    /// A2854 voice value, verified against a local capture: 4-byte header, length, Opus packet (TOC 0xB8).
    /// Returns nil for any other notification. Default handle 0x36 is the voice attribute on that remote.
    public func opusPacket(attributeHandle expected: UInt16 = 0x36) -> [UInt8]? {
        guard attributeHandle == expected, value.count >= 6 else { return nil }
        let length = Int(value[4])
        guard value[5] == 0xB8, length > 0, 5 + length <= value.count else { return nil }
        return Array(value[5..<(5 + length)])
    }
}
