import XCTest
@testable import WandCore

final class PacketLogParserTests: XCTestCase {
    func testSplitsFragmentsAndReadsVoicePacket() {
        let value: [UInt8] = [9, 9, 9, 9, 3, 0xB8, 0x11, 0x22]
        let att: [UInt8] = [0x1B, 0x36, 0x00] + value
        var l2cap: [UInt8] = [UInt8(att.count), 0, 4, 0]
        l2cap.append(contentsOf: att)
        let first = acl(handle: 0x12, pb: 2, body: Array(l2cap.prefix(6)))
        let second = acl(handle: 0x12, pb: 1, body: Array(l2cap.dropFirst(6)))
        var bytes = pklg(type: 0x00, payload: [0xAA])
        bytes.append(contentsOf: pklg(type: 0x03, payload: first))
        bytes.append(contentsOf: pklg(type: 0x03, payload: second))

        let parser = PacketLogParser()
        XCTAssertEqual(parser.append(Data(bytes.prefix(5))), [])
        let notes = parser.append(Data(bytes.dropFirst(5)))
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes[0].connectionHandle, 0x12)
        XCTAssertEqual(notes[0].attributeHandle, 0x36)
        XCTAssertEqual(notes[0].opusPacket(), [0xB8, 0x11, 0x22])
        XCTAssertNil(notes[0].opusPacket(attributeHandle: 0x10))
    }

    func testInterleavedConnectionsKeepTheirOwnFragments() {
        let a = voicePDU(marker: 0x11), b = voicePDU(marker: 0x22)
        let bytes = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(a.prefix(6))))
            + pklg(type: 3, payload: acl(handle: 2, pb: 2, body: Array(b.prefix(6))))
            + pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(a.dropFirst(6))))
            + pklg(type: 3, payload: acl(handle: 2, pb: 1, body: Array(b.dropFirst(6))))
        for chunkSize in [1, 37, 4096] {
            let notes = replay(bytes, chunkSize: chunkSize)
            XCTAssertEqual(notes.map(\.connectionHandle), [1, 2])
            XCTAssertEqual(notes.compactMap { $0.opusPacket() }, [[0xB8, 0x11], [0xB8, 0x22]])
        }
    }

    func testContinuationFromAnotherConnectionCannotCompleteVoice() {
        let pdu = voicePDU()
        let bytes = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(6))))
            + pklg(type: 3, payload: acl(handle: 2, pb: 1, body: Array(pdu.dropFirst(6))))
        XCTAssertTrue(replay(bytes).isEmpty)
    }

    func testDisconnectDiscardsOnlyThatConnectionsFragments() {
        let a = voicePDU(marker: 0x11), b = voicePDU(marker: 0x22)
        let bytes = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(a.prefix(6))))
            + pklg(type: 3, payload: acl(handle: 2, pb: 2, body: Array(b.prefix(6))))
            + pklg(type: 1, payload: [0x05, 0x04, 0, 1, 0, 0x13])
            + pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(a.dropFirst(6))))
            + pklg(type: 3, payload: acl(handle: 2, pb: 1, body: Array(b.dropFirst(6))))
        let notes = replay(bytes)
        XCTAssertEqual(notes.map(\.connectionHandle), [2])
        XCTAssertEqual(notes.compactMap { $0.opusPacket() }, [[0xB8, 0x22]])
    }

    func testDisconnectPreventsOldContinuationAndAllowsHandleReuse() {
        let pdu = voicePDU()
        let bytes = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(6))))
            + pklg(type: 1, payload: [0x05, 0x04, 0, 1, 0, 0x13])
            + pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(pdu.dropFirst(6))))
        XCTAssertTrue(replay(bytes).isEmpty)
        XCTAssertEqual(replay(bytes + pklg(type: 3, payload: acl(handle: 1, pb: 2, body: pdu))).count, 1)
    }

    func testInvalidBoundariesAndOversizedPDUsAreDiscarded() {
        let pdu = voicePDU()
        for boundary: UInt16 in [0, 3] {
            let bytes = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(6))))
                + pklg(type: 3, payload: acl(handle: 1, pb: boundary, body: Array(pdu.dropFirst(6))))
            XCTAssertTrue(replay(bytes).isEmpty)
        }
        XCTAssertTrue(replay(pklg(type: 3, payload: acl(handle: 1, pb: 2, body: pdu + [0]))).isEmpty)
    }

    func testMalformedACLLengthDiscardsPartialPDU() {
        let pdu = voicePDU()
        let start = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(6))))
        let end = pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(pdu.dropFirst(6))))
        // Header declares two payload bytes but contains only one.
        let bad = pklg(type: 3, payload: [1, 0x10, 2, 0, 0])
        XCTAssertTrue(replay(start + bad + end).isEmpty)
    }

    func testResetDiscardsRecordBytesAndACLFragments() {
        let parser = PacketLogParser()
        let pdu = voicePDU()
        let start = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(6))))
        let end = pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(pdu.dropFirst(6))))
        let full = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: pdu))
        XCTAssertTrue(parser.append(Data(start + Array(end.prefix(5)))).isEmpty)
        parser.reset()
        XCTAssertTrue(parser.append(Data(end)).isEmpty)
        XCTAssertEqual(parser.append(Data(full)).count, 1)
    }

    func testCorruptRecordFramingDiscardsPartialPDU() {
        let parser = PacketLogParser()
        let pdu = voicePDU()
        let start = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(6))))
        let end = pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(pdu.dropFirst(6))))
        XCTAssertTrue(parser.append(Data(start)).isEmpty)
        XCTAssertTrue(parser.append(Data([0xFF, 0xFF, 0xFF, 0xFF])).isEmpty)
        XCTAssertTrue(parser.append(Data(end)).isEmpty)
    }

    func testInvalidDisconnectDoesNotClearConnection() {
        let pdu = voicePDU()
        for event: [UInt8] in [[5, 4, 1, 1, 0, 0x13], [5, 5, 0, 1, 0, 0x13], [5, 4, 0]] {
            let bytes = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(6))))
                + pklg(type: 1, payload: event)
                + pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(pdu.dropFirst(6))))
            XCTAssertEqual(replay(bytes).count, 1)
        }
    }

    func testLongStreamCompactionAndSplitHeaders() {
        let full = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: voicePDU()))
        let bytes = Array(repeating: full, count: 300).flatMap { $0 }
        for chunkSize in [1, 37, 4097] {
            XCTAssertEqual(replay(bytes, chunkSize: chunkSize).count, 300)
        }
        let pdu = voicePDU()
        let splitHeader = pklg(type: 3, payload: acl(handle: 1, pb: 2, body: Array(pdu.prefix(2))))
            + pklg(type: 3, payload: acl(handle: 1, pb: 1, body: Array(pdu.dropFirst(2))))
        XCTAssertEqual(replay(splitHeader).count, 1)
    }

}

private func voicePDU(marker: UInt8 = 0x11) -> [UInt8] {
    let att: [UInt8] = [0x1B, 0x36, 0] + [0, 0, 0, 0, 2, 0xB8, marker]
    return [UInt8(att.count), 0, 4, 0] + att
}

private func replay(_ bytes: [UInt8], chunkSize: Int = 37) -> [ATTNotification] {
    let parser = PacketLogParser()
    return stride(from: 0, to: bytes.count, by: chunkSize).flatMap {
        parser.append(Data(bytes[$0..<min($0 + chunkSize, bytes.count)]))
    }
}

private func pklg(type: UInt8, payload: [UInt8]) -> [UInt8] {
    var out: [UInt8] = []
    func be(_ value: UInt32) {
        out.append(UInt8((value >> 24) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8(value & 0xFF))
    }
    be(UInt32(9 + payload.count))
    be(0)
    be(0)
    out.append(type)
    out.append(contentsOf: payload)
    return out
}

private func acl(handle: UInt16, pb: UInt16, body: [UInt8]) -> [UInt8] {
    let header = handle | (pb << 12)
    let length = UInt16(body.count)
    return [
        UInt8(header & 0xFF), UInt8(header >> 8),
        UInt8(length & 0xFF), UInt8(length >> 8),
    ] + body
}
