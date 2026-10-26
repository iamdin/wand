// Records from a CoreAudio input device chosen by UID (default Wand:Input) for N seconds,
// writes a 48 kHz mono WAV and prints frame count, RMS and peak so a test can judge the audio.
// Usage: RecordInput <out.wav> [seconds=5] [deviceUID=Wand:Input]
import AVFoundation
import CoreAudio
import Foundation

let args = CommandLine.arguments.dropFirst()
guard let outPath = args.first else {
    print("usage: RecordInput <out.wav> [seconds] [deviceUID]")
    exit(2)
}
let seconds = Double(args.dropFirst().first ?? "5") ?? 5
let wantedUID = args.dropFirst(2).first ?? "Wand:Input"

func deviceID(uid: String) -> AudioDeviceID? {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var cfUID = uid as CFString
    var device = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = withUnsafeMutablePointer(to: &cfUID) { pointer in
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                   UInt32(MemoryLayout<CFString>.size), pointer, &size, &device)
    }
    return status == noErr && device != kAudioObjectUnknown ? device : nil
}

guard let device = deviceID(uid: wantedUID) else {
    print("device with UID \(wantedUID) not found")
    exit(1)
}

let engine = AVAudioEngine()
let input = engine.inputNode
var id = device
let setStatus = AudioUnitSetProperty(input.audioUnit!, kAudioOutputUnitProperty_CurrentDevice,
                                     kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
guard setStatus == noErr else {
    print("could not select device: \(setStatus)")
    exit(1)
}
let format = input.inputFormat(forBus: 0)
print("device \(device) format \(format.sampleRate) Hz, \(format.channelCount) ch")

let outURL = URL(fileURLWithPath: outPath)
let file = try AVAudioFile(forWriting: outURL, settings: [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
])
var frames = 0, sumSquares = 0.0, peak: Float = 0
input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
    guard let data = buffer.floatChannelData?[0] else { return }
    for i in 0..<Int(buffer.frameLength) {
        let s = data[i]
        sumSquares += Double(s * s)
        peak = max(peak, abs(s))
    }
    frames += Int(buffer.frameLength)
    try? file.write(from: buffer)
}
try engine.start()
Thread.sleep(forTimeInterval: seconds)
engine.stop()
let rms = (sumSquares / Double(max(frames, 1))).squareRoot()
print(String(format: "frames=%d seconds=%.2f rms=%.4f peak=%.4f -> %@", frames, Double(frames) / format.sampleRate, rms, peak, outPath))
