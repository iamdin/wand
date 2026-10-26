import COpus
import XCTest
@testable import WandCore

final class OpusPCMDecoderTests: XCTestCase {
    func testOpusRoundTrip() throws {
        var err: Int32 = 0
        guard let encoder = opus_encoder_create(48_000, 1, OPUS_APPLICATION_AUDIO, &err) else {
            return XCTFail("opus encoder status \(err)")
        }
        defer { opus_encoder_destroy(encoder) }
        var pcm = [Int16](repeating: 0, count: 960)
        for i in pcm.indices { pcm[i] = Int16(i % 20) * 100 }
        var packet = [UInt8](repeating: 0, count: 400)
        let length = opus_encode(encoder, &pcm, 960, &packet, 400)
        XCTAssertGreaterThan(length, 0)
        let decoded = try OpusPCMDecoder().decode(Array(packet.prefix(Int(length))))
        XCTAssertEqual(decoded?.count, 960)
    }
}
