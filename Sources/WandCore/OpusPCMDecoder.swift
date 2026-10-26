import COpus

/// Decodes one Opus packet to mono Float32 at 48 kHz, the rate the shared ring expects.
public final class OpusPCMDecoder {
    public struct Failure: Error { public let status: Int32 }

    private let state: OpaquePointer

    public init() throws {
        var err: Int32 = 0
        guard let state = opus_decoder_create(48_000, 1, &err), err == OPUS_OK else {
            throw Failure(status: err)
        }
        self.state = state
    }

    deinit { opus_decoder_destroy(state) }

    /// Nil when libopus rejects the packet. `frameSize` is the largest packet we accept (120 ms).
    public func decode(_ packet: [UInt8]) -> [Float]? {
        guard !packet.isEmpty else { return nil }
        var pcm = [Float](repeating: 0, count: 5760)
        let count = packet.withUnsafeBufferPointer { raw in
            opus_decode_float(state, raw.baseAddress, opus_int32(packet.count), &pcm, 5760, 0)
        }
        guard count > 0 else { return nil }
        return Array(pcm[..<Int(count)])
    }
}
