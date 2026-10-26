import CAudioRing
import XCTest

final class AudioRingTests: XCTestCase {
    /// A second writer process (the helper after a restart) must reopen the existing segment.
    func testWriterReopensExistingSegment() {
        let name = "/dev.vibest.wand.test.\(getpid())"
        defer { shm_unlink(name) }
        guard let first = wand_ring_open_writer_named(name) else { return XCTFail("first open failed") }
        let samples: [Float] = [1, 2, 3]
        samples.withUnsafeBufferPointer { wand_ring_write(first, $0.baseAddress, 3) }
        wand_ring_close(first)
        guard let second = wand_ring_open_writer_named(name) else { return XCTFail("reopen failed: \(String(cString: strerror(errno)))") }
        XCTAssertEqual(wand_ring_written(second), 3)
        XCTAssertEqual(wand_ring_at(second, 2), 3)
        wand_ring_close(second)
    }

    func testRingWraps() {
        let ring = UnsafeMutablePointer<WandAudioRing>.allocate(capacity: 1)
        defer { ring.deallocate() }
        wand_ring_init(ring)
        let priming = [Float](repeating: 0, count: Int(WAND_RING_FRAMES) - 2)
        priming.withUnsafeBufferPointer { wand_ring_write(ring, $0.baseAddress, UInt32(priming.count)) }
        let tail: [Float] = [1, 2, 3, 4]
        tail.withUnsafeBufferPointer { wand_ring_write(ring, $0.baseAddress, 4) }
        XCTAssertEqual(wand_ring_written(ring), UInt64(WAND_RING_FRAMES) + 2)
        XCTAssertEqual(wand_ring_at(ring, WAND_RING_FRAMES - 2), 1)
        XCTAssertEqual(wand_ring_at(ring, WAND_RING_FRAMES - 1), 2)
        XCTAssertEqual(wand_ring_at(ring, 0), 3)
        XCTAssertEqual(wand_ring_at(ring, 1), 4)
    }
}
