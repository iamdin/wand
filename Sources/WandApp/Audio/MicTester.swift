import AVFoundation
import CoreAudio
import Foundation

/// Sound check, behind an explicit switch. When armed, the "Wand" input device is opened and kept
/// running, so a Siri press records from the first moment (no engine start-up gap); while Siri is
/// held the audio is kept, and each take with voice becomes a clip (a WAV file under Application
/// Support/Wand/Recordings) that can be played, saved, dragged out or deleted. Nothing plays
/// unless the user asks. While armed, Siri does not send the dictation hotkey (see AppDelegate).
///
/// Device lookup and the engine live on one background queue. Those HAL calls block with no
/// cancel, so the main actor only records intent and publishes UI state.
@MainActor
final class MicTester: NSObject, ObservableObject, AVAudioPlayerDelegate {
    enum Phase: Equatable { case off, ready, recording, heard, silent, noPermission, noDevice, unavailable }

    struct Clip: Identifiable, Equatable {
        let id: UUID
        let url: URL
        let date: Date
        let duration: TimeInterval
        let waveform: [Float]
    }

    nonisolated static let deviceUID = "Wand:Input"
    /// Below this peak the take counts as silence (no voice reached the device).
    nonisolated static let voiceThreshold: Float = 0.02
    nonisolated static let keepClips = 10
    nonisolated static let unavailableMessage = "The microphone didn't respond. Try again."
    nonisolated static let startingMessage = "Starting the microphone…"
    /// shortcut: 2s is a guess; raise it if a healthy open is slower than this.
    nonisolated static let defaultOperationTimeout: TimeInterval = 2

    @Published private(set) var phase: Phase = .off
    /// User asked for Record. Distinct from `armed`, which is only a confirmed running engine.
    @Published private(set) var recordRequested = false
    /// Confirmed engine, not the switch. Hotkeys stay suppressed only while this is true.
    var armed: Bool { engineRunning }
    /// Recent levels (0…1), newest last, for the live meters.
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 28)
    @Published private(set) var clips: [Clip] = []
    @Published private(set) var playingID: UUID?

    private var player: AVAudioPlayer?
    private var buffers: [AVAudioPCMBuffer] = []
    private var sampleRate: Double = 48_000
    private var peak: Float = 0
    private var takeLevels: [Float] = []
    private var capturing = false
    private var siriHeld = false
    /// Engine generation whose tap may fill the current take. Older engines are ignored.
    private var acceptedGeneration: UInt = 0
    private var engineRunning = false
    private var permissionPending = false
    private var permissionToken: UInt = 0
    private var inFlight: UInt?
    private var inFlightIntent: SoundCheckIntent?
    private var pending: SoundCheckIntent?
    private let operationTimeout: TimeInterval
    private let recordingsURL: URL
    private let audio: SoundCheckAudio
    private let gate = SoundCheckGate()
    private let owner: SoundCheckOwner

    nonisolated static let folder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wand/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    init(folder: URL = MicTester.folder, audio: SoundCheckAudio = .live, operationTimeout: TimeInterval = MicTester.defaultOperationTimeout) {
        recordingsURL = folder
        self.audio = audio
        self.operationTimeout = operationTimeout
        owner = SoundCheckOwner(audio: audio, gate: gate)
        super.init()
        owner.tester = self
        loadClips()
    }

    /// The record switch.
    func setArmed(_ on: Bool) {
        if !on {
            cancelRecording()
            return
        }
        recordRequested = true
        if phase == .unavailable { phase = .off }
        guard !engineRunning else { return }
        switch audio.permission() {
        case .notDetermined:
            guard !permissionPending else { return }
            permissionPending = true
            let token = permissionToken
            audio.requestPermission { [weak self] granted in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.permissionPending = false
                        guard self.permissionToken == token, self.recordRequested else { return }
                        if granted { self.request(.arm) } else { self.denyPermission() }
                    }
                }
            }
        case .denied, .restricted:
            denyPermission()
        default:
            request(.arm)
        }
    }

    /// Settings may have changed. Clears a block so Record can be turned on; does not arm by itself.
    /// Looks up a device only while the missing-device recovery is showing.
    func recheckAfterSettings() {
        switch phase {
        case .noPermission:
            let granted = audio.permission() == .authorized
            if SoundCheckRecovery.afterReturn(gate: .permission, permissionGranted: granted, deviceAvailable: false) == .readyToAsk {
                phase = .off
            }
        case .noDevice:
            request(.probe)
        default:
            break
        }
    }

    /// Siri edges while the engine is confirmed up. A dead engine is restarted off the main actor;
    /// this does not wait, and a late restart cannot start a take by itself. Release is handled
    /// even while that restart is still pending, so the take cannot resume after the button is up.
    func siri(pressed: Bool) {
        if !pressed {
            siriHeld = false
            if capturing {
                capturing = false
                saveTake()
            }
            return
        }
        // A press during the first start is ignored. A press during a live restart is remembered
        // and records only if it is still held when that engine is ready.
        guard recordRequested else { return }
        stop()
        if engineRunning {
            siriHeld = true
            beginCapture()
            return
        }
        let liveRestart = inFlightIntent == .restart && inFlight.map { gate.isCurrent($0) } == true
        let waitingEngine = phase == .heard || phase == .silent || phase == .ready
        guard liveRestart || waitingEngine else { return }
        siriHeld = true
        request(.restart)
    }

    fileprivate func configurationChanged() {
        guard recordRequested else { return }
        engineRunning = false
        if phase == .ready || phase == .recording { phase = .off }
        AppLog.write("sound check: audio configuration changed; restarting engine")
        request(.restart)
    }

    fileprivate func ingest(_ buffer: AVAudioPCMBuffer?, rms: Float, peak samplePeak: Float, generation: UInt) {
        guard generation == acceptedGeneration, capturing else { return }
        if let buffer { buffers.append(buffer) }
        peak = max(peak, samplePeak)
        let level = min(1, rms * 8)
        levels = Array(levels.dropFirst()) + [level]
        takeLevels.append(level)
    }

    // MARK: One in-flight HAL operation

    private func request(_ intent: SoundCheckIntent) {
        guard let current = inFlight else { begin(intent); return }
        let live = gate.isCurrent(current)
        switch intent {
        case .disarm:
            pending = .disarm
        case .arm:
            // One follow-up. A live arm or restart already opens the engine; probe and disarm do not.
            if pending == .disarm {
                pending = .arm
            } else if live && pending == nil && (inFlightIntent == .arm || inFlightIntent == .restart) {
                return
            } else {
                pending = .arm
            }
        case .restart:
            if pending == .disarm || pending == .arm { return }
            if live && pending == nil && (inFlightIntent == .arm || inFlightIntent == .restart) { return }
            pending = .restart
        case .probe:
            if pending != nil || (live && inFlightIntent == .probe) { return }
            if inFlightIntent == .probe { pending = .probe }
        }
    }

    private func begin(_ intent: SoundCheckIntent) {
        let generation = gate.issue()
        inFlight = generation
        inFlightIntent = intent
        let timeout = operationTimeout
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            MainActor.assumeIsolated { self?.timedOut(generation) }
        }
        owner.perform(intent, generation: generation) { [weak self] result in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finish(generation, result) }
            }
        }
    }

    private func timedOut(_ generation: UInt) {
        guard inFlight == generation else { return }
        gate.retire(generation)
        engineRunning = false
        acceptedGeneration = 0
        guard recordRequested, inFlightIntent == .arm || inFlightIntent == .restart else { return }
        phase = .unavailable
    }

    private func finish(_ generation: UInt, _ result: SoundCheckResult) {
        guard inFlight == generation else { return }
        inFlight = nil
        inFlightIntent = nil
        let current = gate.isCurrent(generation)
        switch result {
        case .ready(let rate, let device):
            if current, recordRequested {
                engineRunning = true
                sampleRate = rate
                acceptedGeneration = generation
                if siriHeld, capturing {
                    phase = .recording
                } else if siriHeld {
                    beginCapture()
                } else if phase != .heard, phase != .silent, phase != .unavailable {
                    phase = .ready
                }
                AppLog.write("sound check armed: device=\(device) format=\(rate)Hz")
            } else {
                engineRunning = false
                acceptedGeneration = 0
                if pending == nil { pending = .disarm }
            }
        case .noDevice:
            engineRunning = false
            acceptedGeneration = 0
            if current, recordRequested {
                recordRequested = false
                phase = .noDevice
                AppLog.write("sound check start failed: device unavailable")
            }
        case .stale, .stopped:
            if !current || !recordRequested { engineRunning = false }
            acceptedGeneration = 0
        case .probed(let found):
            guard current, phase == .noDevice else { break }
            if SoundCheckRecovery.afterReturn(gate: .device, permissionGranted: true, deviceAvailable: found) == .readyToAsk {
                phase = .off
            }
        }
        guard let next = pending else { return }
        pending = nil
        begin(next)
    }

    private func cancelRecording() {
        permissionToken &+= 1
        permissionPending = false
        recordRequested = false
        capturing = false
        siriHeld = false
        acceptedGeneration = 0
        let stopEngine = engineRunning || inFlight != nil
        engineRunning = false
        levels = Array(repeating: 0, count: levels.count)
        phase = .off
        if let generation = inFlight {
            gate.retire(generation)
            pending = stopEngine ? .disarm : nil
            return
        }
        pending = nil
        if stopEngine { begin(.disarm) }
    }

    private func denyPermission() {
        recordRequested = false
        engineRunning = false
        phase = .noPermission
    }

    private func beginCapture() {
        buffers = []
        takeLevels = []
        peak = 0
        capturing = true
        phase = .recording
    }

    // MARK: Clips

    private func saveTake() {
        levels = Array(repeating: 0, count: levels.count)
        let preserveRecovery = phase == .unavailable
        let frames = buffers.reduce(0) { $0 + Int($1.frameLength) }
        AppLog.write(String(format: "sound check take: buffers=%d frames=%d peak=%.4f engineRunning=%@",
                            buffers.count, frames, peak, String(engineRunning)))
        guard peak >= Self.voiceThreshold, !buffers.isEmpty else {
            if !preserveRecovery { phase = .silent }
            return
        }
        let date = Date()
        let url = recordingsURL.appendingPathComponent("Wand \(Self.fileStamp.string(from: date)).wav")
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ])
            for buffer in buffers { try file.write(from: buffer) }
        } catch {
            AppLog.write("sound check save failed: \(error)")
            if !preserveRecovery { phase = .silent }
            return
        }
        let clip = Clip(id: UUID(), url: url, date: date, duration: Double(frames) / sampleRate,
                        waveform: Self.downsample(takeLevels, to: 48))
        clips.insert(clip, at: 0)
        trim()
        buffers = []
        if !preserveRecovery { phase = .heard }
    }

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
        let urls = (try? FileManager.default.contentsOfDirectory(at: recordingsURL, includingPropertiesForKeys: [.creationDateKey]))?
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
}

/// Whether the remote stays in sound check. Record requested and Wand visible is enough;
/// the engine does not have to be running. AppDelegate uses this for both the Siri edge and the hotkey.
enum SoundCheckRoute {
    static func active(recordRequested: Bool, appActive: Bool, windowVisible: Bool) -> Bool {
        recordRequested && appActive && windowVisible
    }

    /// Release always notifies the tester. A press notifies only while sound check owns the remote.
    static func siriEdge(holding: Bool, recordRequested: Bool, appActive: Bool, windowVisible: Bool) -> (notifyTester: Bool, sendHotkey: Bool) {
        let owning = active(recordRequested: recordRequested, appActive: appActive, windowVisible: windowVisible)
        return (!holding || owning, !owning)
    }
}

protocol SoundCheckEngine: AnyObject {
    var isRunning: Bool { get }
    var sampleRate: Double { get }
    /// Object that posts `AVAudioEngineConfigurationChange`. The real engine, not a wrapper.
    var configurationObject: AnyObject { get }
    func stop()
}

struct SoundCheckAudio: @unchecked Sendable {
    var permission: () -> AVAuthorizationStatus
    var requestPermission: (@escaping (Bool) -> Void) -> Void
    var lookupDevice: (String) -> AudioDeviceID?
    var start: (AudioDeviceID, @escaping (AVAudioPCMBuffer?, Float, Float) -> Void) throws -> any SoundCheckEngine

    static let live = SoundCheckAudio(
        permission: { AVCaptureDevice.authorizationStatus(for: .audio) },
        requestPermission: { callback in
            AVCaptureDevice.requestAccess(for: .audio) { callback($0) }
        },
        lookupDevice: { uid in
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
        },
        start: { device, ingest in
            let engine = AVAudioEngine()
            var id = device
            let input = engine.inputNode
            guard let unit = input.audioUnit,
                  AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
                throw SoundCheckStartError.noDevice
            }
            let format = input.inputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                guard let data = buffer.floatChannelData?[0] else { return }
                var sum: Float = 0, maxValue: Float = 0
                for i in 0..<Int(buffer.frameLength) { let s = abs(data[i]); sum += s * s; maxValue = max(maxValue, s) }
                let rms = (sum / Float(max(1, buffer.frameLength))).squareRoot()
                ingest(buffer.copy() as? AVAudioPCMBuffer, rms, maxValue)
            }
            do {
                try engine.start()
            } catch {
                input.removeTap(onBus: 0)
                engine.stop()
                throw error
            }
            return LiveSoundCheckEngine(engine: engine, sampleRate: format.sampleRate)
        }
    )
}

private enum SoundCheckStartError: Error { case noDevice }

private final class LiveSoundCheckEngine: SoundCheckEngine {
    let engine: AVAudioEngine
    let sampleRate: Double
    var configurationObject: AnyObject { engine }
    var isRunning: Bool { engine.isRunning }
    init(engine: AVAudioEngine, sampleRate: Double) {
        self.engine = engine
        self.sampleRate = sampleRate
    }
    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

private enum SoundCheckIntent: Equatable { case arm, restart, disarm, probe }

private enum SoundCheckResult {
    case ready(Double, AudioDeviceID)
    case noDevice
    case stale
    case stopped
    case probed(Bool)
}

private final class SoundCheckGate: @unchecked Sendable {
    private let lock = NSLock()
    private var current: UInt = 0

    func issue() -> UInt {
        lock.lock(); defer { lock.unlock() }
        current &+= 1
        return current
    }

    func retire(_ generation: UInt) {
        lock.lock(); defer { lock.unlock() }
        if current == generation { current &+= 1 }
    }

    func isCurrent(_ generation: UInt) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return current == generation
    }
}

/// Serial owner of lookup / engine / isRunning. At most one `perform` is queued by MicTester.
private final class SoundCheckOwner: @unchecked Sendable {
    weak var tester: MicTester?
    private let queue = DispatchQueue(label: "wand.soundcheck")
    private let audio: SoundCheckAudio
    private let gate: SoundCheckGate
    private var engine: (any SoundCheckEngine)?
    private var observer: NSObjectProtocol?

    init(audio: SoundCheckAudio, gate: SoundCheckGate) {
        self.audio = audio
        self.gate = gate
    }

    func perform(_ intent: SoundCheckIntent, generation: UInt, done: @escaping (SoundCheckResult) -> Void) {
        let uid = MicTester.deviceUID
        queue.async { [weak self] in
            guard let self else { return }
            let result: SoundCheckResult
            switch intent {
            case .arm, .restart:
                result = self.open(uid: uid, generation: generation)
            case .disarm:
                self.stopEngine()
                result = .stopped
            case .probe:
                guard self.gate.isCurrent(generation) else { result = .stale; break }
                result = .probed(self.audio.lookupDevice(uid) != nil)
            }
            done(result)
        }
    }

    private func open(uid: String, generation: UInt) -> SoundCheckResult {
        stopEngine()
        guard gate.isCurrent(generation) else { return .stale }
        guard let device = audio.lookupDevice(uid) else { return .noDevice }
        guard gate.isCurrent(generation) else { return .stale }
        let opened: any SoundCheckEngine
        do {
            opened = try audio.start(device) { [weak tester] buffer, rms, peak in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        tester?.ingest(buffer, rms: rms, peak: peak, generation: generation)
                    }
                }
            }
        } catch {
            return .noDevice
        }
        guard gate.isCurrent(generation) else {
            opened.stop()
            return .stale
        }
        guard opened.isRunning else {
            opened.stop()
            return .noDevice
        }
        engine = opened
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                          object: opened.configurationObject, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tester?.configurationChanged() }
        }
        return .ready(opened.sampleRate, device)
    }

    private func stopEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine = nil
    }
}
