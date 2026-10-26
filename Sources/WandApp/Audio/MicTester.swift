import AVFoundation
import CoreAudio
import Foundation

/// Sound check, behind an explicit switch. When armed, the "Wand" input device is opened and kept
/// running, so a Siri press records from the first moment (no engine start-up gap); while Siri is
/// held the audio is kept, and each take with voice becomes a clip (a WAV file under Application
/// Support/Wand/Recordings) that can be played, saved, dragged out or deleted. Nothing plays
/// unless the user asks. While armed, Siri does not send the dictation hotkey (see AppDelegate).
@MainActor
final class MicTester: NSObject, ObservableObject, AVAudioPlayerDelegate {
    enum Phase: Equatable { case off, ready, recording, heard, silent, noPermission, noDevice }

    struct Clip: Identifiable, Equatable {
        let id: UUID
        let url: URL
        let date: Date
        let duration: TimeInterval
        let waveform: [Float]
    }

    static let deviceUID = "Wand:Input"
    /// Below this peak the take counts as silence (no voice reached the device).
    static let voiceThreshold: Float = 0.02
    static let keepClips = 10

    @Published private(set) var phase: Phase = .off
    var armed: Bool { phase != .off && phase != .noPermission && phase != .noDevice }
    /// Recent levels (0…1), newest last, for the live meters.
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 28)
    @Published private(set) var clips: [Clip] = []
    @Published private(set) var playingID: UUID?

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayer?
    private var buffers: [AVAudioPCMBuffer] = []
    private var format: AVAudioFormat?
    private var peak: Float = 0
    private var takeLevels: [Float] = []

    static let folder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wand/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    override init() {
        super.init()
        loadClips()
    }

    private var capturing = false
    private var configObserver: NSObjectProtocol?

    /// The record switch.
    func setArmed(_ on: Bool) {
        on ? arm() : disarm()
    }

    /// Settings may have changed. Clears a block so Record can be turned on; does not arm by itself.
    func recheckAfterSettings() {
        let gate: SoundCheckRecovery.Gate
        switch phase {
        case .noPermission: gate = .permission
        case .noDevice: gate = .device
        default: gate = .other
        }
        let granted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let device = Self.deviceID(uid: Self.deviceUID) != nil
        if SoundCheckRecovery.afterReturn(gate: gate, permissionGranted: granted, deviceAvailable: device) == .readyToAsk {
            phase = .off
        }
    }

    /// Siri edges while armed: keep audio between press and release.
    func siri(pressed: Bool) {
        guard armed else { return }
        if pressed {
            stop()
            // A long-running engine can be stopped by macOS (device or format change); restart it.
            if engine?.isRunning != true {
                AppLog.write("sound check: engine not running at Siri press; restarting")
                restartEngine()
                guard engine?.isRunning == true else { return }
            }
            buffers = []
            takeLevels = []
            peak = 0
            capturing = true
            phase = .recording
        } else if capturing {
            capturing = false
            saveTake()
        }
    }

    // MARK: Recording

    private func arm() {
        guard engine == nil else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in if granted { self.arm() } else { self.phase = .noPermission } }
            }
            return
        case .denied, .restricted:
            phase = .noPermission
            return
        default:
            break
        }
        guard let device = Self.deviceID(uid: Self.deviceUID) else { phase = .noDevice; return }
        let engine = AVAudioEngine()
        var id = device
        let input = engine.inputNode
        guard let unit = input.audioUnit,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                   &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { phase = .noDevice; return }
        let format = input.inputFormat(forBus: 0)
        self.format = format
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let data = buffer.floatChannelData?[0] else { return }
            var sum: Float = 0, maxValue: Float = 0
            for i in 0..<Int(buffer.frameLength) { let s = abs(data[i]); sum += s * s; maxValue = max(maxValue, s) }
            let rms = (sum / Float(max(1, buffer.frameLength))).squareRoot()
            let copy = buffer.copy() as? AVAudioPCMBuffer
            Task { @MainActor in
                guard let self, self.capturing else { return }
                if let copy { self.buffers.append(copy) }
                self.peak = max(self.peak, maxValue)
                let level = min(1, rms * 8)
                self.levels = Array(self.levels.dropFirst()) + [level]
                self.takeLevels.append(level)
            }
        }
        do {
            try engine.start()
            self.engine = engine
            phase = .ready
            AppLog.write("sound check armed: device=\(device) format=\(format.sampleRate)Hz/\(format.channelCount)ch")
            // macOS stops an engine whose device configuration changes (another app opening the
            // device, sample-rate changes); bring it back instead of silently recording nothing.
            configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                    object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    AppLog.write("sound check: audio configuration changed; restarting engine")
                    self?.restartEngine()
                }
            }
        } catch {
            AppLog.write("sound check start failed: \(error)")
            phase = .noDevice
        }
    }

    private func restartEngine() {
        let wasCapturing = capturing
        teardownEngine()
        arm()
        capturing = wasCapturing && engine?.isRunning == true
        if capturing { phase = .recording }
    }

    private func teardownEngine() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private func disarm() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        capturing = false
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        levels = Array(repeating: 0, count: levels.count)
        phase = .off
    }

    private func saveTake() {
        levels = Array(repeating: 0, count: levels.count)
        let frames = buffers.reduce(0) { $0 + Int($1.frameLength) }
        AppLog.write(String(format: "sound check take: buffers=%d frames=%d peak=%.4f engineRunning=%@",
                            buffers.count, frames, peak, String(engine?.isRunning == true)))
        guard peak >= Self.voiceThreshold, let format, !buffers.isEmpty else { phase = .silent; return }
        let date = Date()
        let url = Self.folder.appendingPathComponent("Wand \(Self.fileStamp.string(from: date)).wav")
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ])
            for buffer in buffers { try file.write(from: buffer) }
        } catch {
            AppLog.write("sound check save failed: \(error)")
            phase = .silent
            return
        }
        let clip = Clip(id: UUID(), url: url, date: date, duration: Double(frames) / format.sampleRate,
                        waveform: Self.downsample(takeLevels, to: 48))
        clips.insert(clip, at: 0)
        trim()
        buffers = []
        phase = .heard
    }

    // MARK: Clips

    func togglePlay(_ clip: Clip) {
        if playingID == clip.id { stop(); return }
        stop()
        guard let player = try? AVAudioPlayer(contentsOf: clip.url) else { return }
        player.delegate = self
        player.play()
        self.player = player
        playingID = clip.id
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }

    func delete(_ clip: Clip) {
        if playingID == clip.id { stop() }
        try? FileManager.default.removeItem(at: clip.url)
        clips.removeAll { $0.id == clip.id }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if self.player === player { self.stop() }
        }
    }

    private func trim() {
        while clips.count > Self.keepClips {
            let old = clips.removeLast()
            try? FileManager.default.removeItem(at: old.url)
        }
    }

    /// Clips survive relaunches: rebuild the list (and waveforms) from the files on disk.
    private func loadClips() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.creationDateKey]))?
            .filter { $0.pathExtension == "wav" } ?? []
        clips = urls.compactMap { url -> Clip? in
            guard let file = try? AVAudioFile(forReading: url),
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                  (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData?[0] else { return nil }
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
            let chunk = Int(file.processingFormat.sampleRate / 50)              // 20 ms like the live meter
            var levels: [Float] = []
            var i = 0
            while i < Int(buffer.frameLength) {
                let end = min(i + chunk, Int(buffer.frameLength))
                var sum: Float = 0
                for j in i..<end { sum += data[j] * data[j] }
                levels.append(min(1, (sum / Float(end - i)).squareRoot() * 8))
                i = end
            }
            return Clip(id: UUID(), url: url, date: date, duration: Double(file.length) / file.processingFormat.sampleRate,
                        waveform: Self.downsample(levels, to: 48))
        }
        .sorted { $0.date > $1.date }
        trim()
    }

    private static let fileStamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    private static func downsample(_ values: [Float], to count: Int) -> [Float] {
        guard values.count > count else { return values }
        let step = Double(values.count) / Double(count)
        return (0..<count).map { i in
            let range = Int(Double(i) * step)..<max(Int(Double(i) * step) + 1, Int(Double(i + 1) * step))
            return values[range].max() ?? 0
        }
    }

    private static func deviceID(uid: String) -> AudioDeviceID? {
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
}
