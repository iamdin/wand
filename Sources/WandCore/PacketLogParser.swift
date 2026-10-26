import Foundation

// PacketLogger record, big-endian: [length:u32][seconds:u32][microseconds:u32][type:u8][payload].
// Length counts everything after itself. Type 0x03 = inbound ACL; 0x01 = HCI event.
// ACL boundary 2 starts an L2CAP PDU; 1 continues it. ATT channel is CID 4.
// shortcut: corrupt record framing discards the chunk and partial PDUs; a raw file has no resync marker.

/// Incremental record splitter. Feed bytes as they arrive; returns notifications finished by that chunk.
/// Call append/reset on a single serial queue.
public final class PacketLogParser {
    private var buffer = Data()
    private var offset = 0
    private var pending: [UInt16: Data] = [:]

    public init() {}

    /// A new capture session must not inherit record bytes or ACL fragments from the old one.
    public func reset() {
        buffer.removeAll(keepingCapacity: true)
        offset = 0
        pending.removeAll(keepingCapacity: true)
    }

    public func append(_ chunk: Data) -> [ATTNotification] {
        if offset > 4096 {
            buffer = buffer.subdata(in: offset..<buffer.count)
            offset = 0
        }
        buffer.append(chunk)
        var notes: [ATTNotification] = []
        while buffer.count - offset >= 4 {
            let length = Int(u32be(buffer, offset))
            if length < 9 || length > 1_048_576 {
                reset()
                break
            }
            let total = 4 + length
            if buffer.count - offset < total { break }
            let type = buffer[offset + 12]
            let payload = buffer.subdata(in: (offset + 13)..<(offset + total))
            offset += total
            if type == 0x03, let note = ingestACL(payload) {
                notes.append(note)
            } else if type == 0x01, payload.count == 6,
                      payload[0] == 0x05, payload[1] == 4, payload[2] == 0 {
                // Successful HCI Disconnection Complete; handles can be reused after reconnect.
                pending.removeValue(forKey: u16le(payload, 3) & 0x0FFF)
            }
        }
        if offset == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            offset = 0
        }
        return notes
    }

    private func ingestACL(_ payload: Data) -> ATTNotification? {
        guard payload.count >= 2 else {
            pending.removeAll(keepingCapacity: true)
            return nil
        }
        let header = u16le(payload, 0)
        let connection = header & 0x0FFF
        let previous = pending.removeValue(forKey: connection)
        guard payload.count >= 4, Int(u16le(payload, 2)) == payload.count - 4,
              connection <= 0x0EFF, header & 0xC000 == 0 else { return nil }
        let body = payload.subdata(in: 4..<payload.count)
        let pb = (header >> 12) & 0x3
        var pdu: Data
        if pb == 2 {
            pdu = body
        } else if pb == 1, let previous {
            pdu = previous
            pdu.append(body)
        } else {
            return nil
        }
        // Keep only ATT PDUs. The 16-bit length bounds each connection's partial buffer.
        if pdu.count < 4 {
            pending[connection] = pdu
            return nil
        }
        let length = Int(u16le(pdu, 0))
        guard u16le(pdu, 2) == 4, length >= 3, pdu.count <= 4 + length else { return nil }
        if pdu.count < 4 + length {
            pending[connection] = pdu
            return nil
        }
        guard pdu[4] == 0x1B else { return nil }
        return ATTNotification(
            connectionHandle: connection,
            attributeHandle: u16le(pdu, 5),
            value: Array(pdu.dropFirst(7))
        )
    }
}

private func u16le(_ data: Data, _ index: Int) -> UInt16 {
    UInt16(data[index]) | (UInt16(data[index + 1]) << 8)
}

private func u32be(_ data: Data, _ index: Int) -> UInt32 {
    (UInt32(data[index]) << 24) | (UInt32(data[index + 1]) << 16)
        | (UInt32(data[index + 2]) << 8) | UInt32(data[index + 3])
}
