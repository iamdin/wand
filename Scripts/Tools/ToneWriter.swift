// Test producer for the Wand HAL driver: writes a 440 Hz tone into the shared ring in 20 ms
// bursts (like the helper's Opus frames) with active=1, then marks the ring inactive.
// Build/run: see Scripts/Tools/README.md. Usage: ToneWriter [seconds=5]
import Foundation

let seconds = Double(CommandLine.arguments.dropFirst().first ?? "5") ?? 5
guard let ring = wand_ring_open_writer() else {
    print("wand_ring_open_writer failed: \(String(cString: strerror(errno)))")
    exit(1)
}
let frameSize = 960                       // 20 ms at 48 kHz
var phase = 0.0
let step = 2.0 * Double.pi * 440.0 / 48000.0
var burst = [Float](repeating: 0, count: frameSize)
let bursts = Int(seconds * 50)
print("writing \(bursts) bursts of \(frameSize) frames; written so far=\(wand_ring_written(ring))")
let start = Date()
for i in 0..<bursts {
    for j in 0..<frameSize {
        burst[j] = Float(sin(phase)) * 0.3
        phase += step
    }
    burst.withUnsafeBufferPointer { wand_ring_write(ring, $0.baseAddress, UInt32(frameSize)) }
    wand_ring_set_active(ring, 1)
    let due = start.addingTimeInterval(Double(i + 1) * 0.02)
    Thread.sleep(until: due)
}
wand_ring_set_active(ring, 0)
print("done; written=\(wand_ring_written(ring))")
