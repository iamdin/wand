import CAudioRing
import Foundation
import WandCore

/// HCI stream → PacketLogger records → A2854 voice notifications → Opus → Float32 into the shared ring.
/// Everything runs on `queue`; `status` mirrors the pipeline for the status file.
final class VoicePipeline {
    /// Voice attribute handles seen so far: 0x36 on the A2854 used here, 0x35 on another unit.
    static let voiceAttributeHandles: [UInt16] = [0x36, 0x35]
    /// The remote stops sending within one frame; after this gap the ring is marked inactive.
    static let voiceGap: TimeInterval = 0.3

    private let ring: UnsafeMutablePointer<WandAudioRing>
    private let queue: DispatchQueue
    private let parser = PacketLogParser()
    private var decoder: OpusPCMDecoder
    private var stream: HCIStream?
    private var lastVoice = Date.distantPast
    private(set) var status: StatusFile

    init(ring: UnsafeMutablePointer<WandAudioRing>, queue: DispatchQueue, status: StatusFile) throws {
        self.ring = ring
        self.queue = queue
        self.status = status
        decoder = try OpusPCMDecoder()
    }

    func start() {
        let stream = HCIStream(queue: queue) { [weak self] event in self?.handle(event) }
        self.stream = stream
        queue.async { stream.start() }
    }

    /// Call periodically (200 ms) from `queue`.
    func tick() {
        if Date().timeIntervalSince(lastVoice) > Self.voiceGap { wand_ring_set_active(ring, 0) }
    }

    func shutdown() {
        wand_ring_set_active(ring, 0)
    }

    private func handle(_ event: HCIStream.Event) {
        switch event {
        case .started:
            status.hciConnected = true
            status.lastError = nil
            HelperLog.write("HCI stream started")
        case .failed(let reason):
            status.hciConnected = false
            status.lastError = reason
            resetAfterFailure()
            HelperLog.write("HCI stream failed; retrying: \(reason)")
        case .packet(let data):
            for note in parser.append(data) { ingest(note) }
        }
    }

    private func ingest(_ note: ATTNotification) {
        guard let packet = Self.voiceAttributeHandles.lazy.compactMap({ note.opusPacket(attributeHandle: $0) }).first,
              let pcm = decoder.decode(packet), !pcm.isEmpty else { return }
        pcm.withUnsafeBufferPointer { raw in
            if let base = raw.baseAddress { wand_ring_write(ring, base, UInt32(pcm.count)) }
        }
        wand_ring_set_active(ring, 1)
        lastVoice = Date()
        status.voiceFramesTotal += 1
        status.lastVoiceAt = lastVoice
    }

    /// A new capture session must not inherit record bytes, ACL fragments or decoder state.
    private func resetAfterFailure() {
        parser.reset()
        wand_ring_set_active(ring, 0)
        lastVoice = .distantPast
        do {
            decoder = try OpusPCMDecoder()
        } catch {
            HelperLog.write("opus decoder reset failed: \(error)")
            exit(1)
        }
    }
}
