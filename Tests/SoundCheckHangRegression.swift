import AVFoundation
import Foundation

/// Blocks injected lookup/start/stop and drives MicTester. No live HAL, microphone, or TCC.
///   Tests/run-soundcheck-hang-regression.sh
@main
enum SoundCheckHangRegression {
    @MainActor
    static func main() async {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition {
                failures.append(message)
                fputs("FAIL \(message)\n", stderr)
            }
        }

        await heartbeat(check)
        await noExtraStarts(check)
        await timeoutIgnoresLateSuccess(check)
        await cancelKeepsNewerIntent(check)
        await permissionCancel(check)
        await settingsSkipsHAL(check)
        await tryAgainAfterTimeout(check)
        await armDuringProbeAndDisarm(check)
        await releaseDuringConfigRestart(check)
        await staleTapDoesNotEnterNewTake(check)
        await failedRestartKeepsRecovery(check)
        await pressDuringRestart(check)

        if failures.isEmpty {
            print("sound check hang regression ok")
        } else {
            exit(1)
        }
    }

    @MainActor
    static func heartbeat(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        backend.blockLookup = true
        let tester = makeTester(backend)
        let watch = armWatch(backend.lookupEntered, backend.lookupRelease)
        tester.setArmed(true)
        check(await pump { watch.responsive != nil }, "lookup block did not reach the watchdog")
        check(watch.responsive == true, "main heartbeat while lookup is blocked")
        check(tester.recordRequested && !tester.armed && tester.phase != .ready, "blocked lookup is not Ready")
        check(backend.starts == 0, "lookup block must not start an engine")
        backend.lookupRelease.signal()
        _ = await pump { tester.phase == .ready || tester.phase == .noDevice || tester.phase == .unavailable }
    }

    @MainActor
    static func noExtraStarts(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        backend.blockStart = true
        let tester = makeTester(backend)
        tester.setArmed(true)
        check(await pump { backend.starts == 1 }, "start did not begin")
        check(await mainResponds(), "main heartbeat while start is blocked")
        tester.setArmed(true)
        tester.setArmed(true)
        tester.siri(pressed: true)
        tester.recheckAfterSettings()
        if let engine = backend.engine {
            NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(backend.starts == 1, "repeated arm/siri/recheck/config queued another start")
        check(backend.lookups == 1, "repeated events queued another lookup")
        backend.blockStart = false
        backend.startRelease.signal()
        check(await pump { tester.phase == .ready && tester.armed }, "unblocked start should confirm ready")
        check(tester.recordRequested, "confirmed ready stays requested")
        check(backend.starts == 1, "confirming ready started a second engine")

        backend.blockStop = true
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: backend.engine)
        check(await pump { backend.stops == 1 }, "config restart did not stop")
        let starts = backend.starts
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: backend.engine)
        tester.setArmed(true)
        tester.siri(pressed: true)
        tester.siri(pressed: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(backend.starts == starts, "config storm queued another start behind the hung stop")
        check(backend.stops == 1, "config storm queued another stop")
        check(tester.phase != .ready, "restart must not stay Ready while the engine is down")
        backend.blockStop = false
        backend.stopRelease.signal()
        check(await pump { tester.phase == .ready }, "one coalesced restart should confirm ready")
        check(backend.starts == starts + 1, "config storm started more than one follow-up")
    }

    @MainActor
    static func timeoutIgnoresLateSuccess(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        backend.blockStart = true
        let folder = tempFolder()
        let clip = writeClip(in: folder)
        let tester = MicTester(folder: folder, audio: backend.audio(), operationTimeout: 0.2)
        let clips = tester.clips.count
        check(clips == 1 && clip != nil, "fixture clip did not load")
        tester.setArmed(true)
        check(await pump { tester.phase == .unavailable }, "hung start did not time out")
        check(await mainResponds(), "main heartbeat after timeout, start still blocked")
        check(!tester.armed && tester.phase != .ready, "timeout invented Ready")
        check(tester.recordRequested, "timeout dropped the recording request")
        check(backend.starts == 1, "timeout queued another start")
        backend.blockStart = false
        backend.startRelease.signal()
        check(await pump { backend.stops >= 1 }, "late success did not stop its engine")
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(tester.phase == .unavailable && !tester.armed, "late success armed after timeout")
        check(backend.starts == 1, "late success started another engine")
        check(tester.clips.count == clips, "late cleanup dropped clips")
        check(FileManager.default.fileExists(atPath: clip?.path ?? ""), "late cleanup deleted the clip file")
    }

    @MainActor
    static func cancelKeepsNewerIntent(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        backend.blockStart = true
        let tester = makeTester(backend)
        tester.setArmed(true)
        check(await pump { backend.starts == 1 }, "cancel setup did not reach start")
        check(await mainResponds(), "main heartbeat while cancelling a hung start")
        tester.setArmed(false)
        check(!tester.recordRequested && tester.phase == .off && !tester.armed, "cancel did not return the UI")
        tester.siri(pressed: true)
        tester.recheckAfterSettings()
        check(backend.starts == 1, "cancel let another start pile up")
        tester.setArmed(true)
        check(backend.starts == 1, "newer arm ran before the cancelled engine finished")
        backend.blockStart = false
        backend.startRelease.signal()
        check(await pump { tester.phase == .ready && tester.armed }, "newer arm lost to the late completion")
        check(backend.starts == 2 && backend.stops >= 1, "cancel piled more than the one newer request")
    }

    @MainActor
    static func permissionCancel(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        backend.permission = .notDetermined
        let tester = makeTester(backend)
        tester.setArmed(true)
        check(backend.permissionCallback != nil, "permission request was not delivered")
        check(backend.lookups == 0 && backend.starts == 0, "permission prompt touched HAL")
        tester.setArmed(false)
        backend.permissionCallback?(true)
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(backend.lookups == 0 && backend.starts == 0, "cancelled permission completion armed")
        check(tester.phase == .off && !tester.armed && !tester.recordRequested, "cancelled permission changed the UI into recording")
    }

    @MainActor
    static func settingsSkipsHAL(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        backend.permission = .denied
        let tester = makeTester(backend)
        tester.setArmed(true)
        check(tester.phase == .noPermission && backend.lookups == 0, "denied permission queried the device")
        backend.permission = .authorized
        tester.recheckAfterSettings()
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(tester.phase == .off && backend.lookups == 0 && backend.starts == 0, "permission return queried HAL or armed")

        backend.device = nil
        tester.setArmed(true)
        check(await pump { tester.phase == .noDevice }, "missing device did not settle")
        check(backend.starts == 0 && backend.lookups == 1, "missing device started an engine")
        tester.recheckAfterSettings()
        check(await pump { backend.lookups == 2 }, "device recovery did not look once")
        check(tester.phase == .noDevice && backend.starts == 0, "absent device cleared the block")
        backend.device = 7
        tester.recheckAfterSettings()
        check(await pump { tester.phase == .off }, "device return did not clear the block")
        check(backend.starts == 0 && !tester.armed, "device return started recording")
        let lookups = backend.lookups
        tester.recheckAfterSettings()
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(backend.lookups == lookups, "recheck with no device block queried HAL")

        tester.setArmed(true)
        check(await pump { tester.phase == .ready }, "arm after device return failed")
        let afterReady = backend.lookups
        tester.recheckAfterSettings()
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(backend.lookups == afterReady && tester.phase == .ready, "recheck while ready queried HAL")

        let slow = FakeAudio()
        slow.device = nil
        let recovery = MicTester(folder: tempFolder(), audio: slow.audio(), operationTimeout: 0.2)
        recovery.setArmed(true)
        check(await pump { recovery.phase == .noDevice }, "probe setup did not reach no-device")
        slow.blockLookup = true
        slow.device = 4
        recovery.recheckAfterSettings()
        check(await pump { slow.lookups == 2 }, "device recheck did not look")
        try? await Task.sleep(nanoseconds: 400_000_000)
        check(recovery.phase == .noDevice && !recovery.armed, "probe timeout cleared the missing device")
        slow.lookupRelease.signal()
        try? await Task.sleep(nanoseconds: 150_000_000)
        check(recovery.phase == .noDevice && slow.starts == 0, "late device lookup armed or cleared the block")
    }

    @MainActor
    static func tryAgainAfterTimeout(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        backend.blockStart = true
        let folder = tempFolder()
        let clip = writeClip(in: folder)
        let tester = MicTester(folder: folder, audio: backend.audio(), operationTimeout: 0.2)
        let clips = tester.clips.count
        check(clips == 1 && clip != nil, "try-again fixture clip did not load")
        tester.setArmed(true)
        check(await pump { tester.phase == .unavailable }, "try-again setup did not time out")
        backend.blockStart = false
        backend.startRelease.signal()
        check(await pump { backend.stops >= 1 }, "timed-out engine was not stopped")
        check(tester.phase == .unavailable, "timeout did not keep the error")
        tester.setArmed(true)
        check(await pump { tester.phase == .ready && tester.armed }, "Try Again stayed unavailable")
        check(backend.starts == 2, "Try Again did not start one new engine")
        check(tester.clips.count == clips, "Try Again dropped clips")
        check(FileManager.default.fileExists(atPath: clip?.path ?? ""), "Try Again deleted the clip file")
    }

    @MainActor
    static func armDuringProbeAndDisarm(_ check: (Bool, String) -> Void) async {
        let probe = FakeAudio()
        probe.device = nil
        let tester = makeTester(probe)
        tester.setArmed(true)
        check(await pump { tester.phase == .noDevice }, "probe setup did not reach no-device")
        probe.blockLookup = true
        probe.device = 4
        tester.recheckAfterSettings()
        check(await pump { probe.lookups == 2 }, "probe did not start")
        tester.setArmed(true)
        tester.setArmed(true)
        check(probe.starts == 0, "arm ran beside the probe")
        probe.blockLookup = false
        probe.lookupRelease.signal()
        check(await pump { tester.phase == .ready && tester.armed }, "arm during probe was dropped")
        check(probe.starts == 1, "arm during probe started more than once")

        let disarm = FakeAudio()
        let armed = makeTester(disarm)
        armed.setArmed(true)
        check(await pump { armed.phase == .ready }, "disarm setup did not arm")
        disarm.blockStop = true
        armed.setArmed(false)
        check(await pump { disarm.stops == 1 }, "disarm did not stop")
        armed.setArmed(true)
        armed.setArmed(true)
        check(disarm.starts == 1, "arm ran beside the disarm")
        disarm.blockStop = false
        disarm.stopRelease.signal()
        check(await pump { armed.phase == .ready && armed.armed && armed.recordRequested }, "arm during disarm was dropped")
        check(disarm.starts == 2, "arm during disarm started more than once")
    }

    @MainActor
    static func releaseDuringConfigRestart(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        let tester = makeTester(backend)
        tester.setArmed(true)
        check(await pump { tester.phase == .ready }, "restart setup did not arm")
        tester.siri(pressed: true)
        check(tester.phase == .recording, "siri press did not record")
        backend.blockStop = true
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: backend.engine)
        check(await pump { backend.stops == 1 }, "config restart did not reach stop")
        tester.siri(pressed: false)
        check(tester.phase == .silent, "siri release during restart did not finish the take")
        backend.blockStop = false
        backend.stopRelease.signal()
        check(await pump { backend.starts == 2 }, "config restart did not finish")
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(tester.phase != .recording, "restart resumed a released take")
        check(tester.phase == .silent, "finished take was overwritten")
    }

    @MainActor
    static func staleTapDoesNotEnterNewTake(_ check: (Bool, String) -> Void) async {
        let backend = FakeAudio()
        let tester = makeTester(backend)
        tester.setArmed(true)
        check(await pump { tester.phase == .ready && backend.taps.count == 1 }, "tap setup did not arm")
        tester.siri(pressed: true)
        backend.taps[0](nil, 1, 1)
        check(await pump { tester.levels.last == 1 }, "live tap did not reach the take")
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: backend.engine)
        check(await pump { backend.starts == 2 && tester.phase == .recording }, "new engine did not resume the held take")
        let levels = tester.levels
        backend.taps[0](nil, 1, 1)
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(tester.levels == levels, "stale tap entered the new take")
        backend.taps[1](nil, 0.5, 0.5)
        check(await pump { tester.levels != levels }, "new engine tap was rejected")
    }

    /// Timeout of a blocked configuration restart must not turn the saved take into success.
    @MainActor
    static func failedRestartKeepsRecovery(_ check: (Bool, String) -> Void) async {
        let heard = await failedRestart(check, samples: true, releaseAfterTimeout: true)
        check(heard.phase == .ready && heard.armed && heard.recordRequested, "audio retry did not stay armed")
        check(heard.clips >= 2, "audio take was not saved")
        check(heard.previousClip, "failed restart deleted the existing clip")

        let silent = await failedRestart(check, samples: false, releaseAfterTimeout: true)
        check(silent.phase == .ready && silent.armed && silent.recordRequested, "silent retry did not arm")
        check(silent.clips == 1, "silent take invented a clip")

        let early = await failedRestart(check, samples: true, releaseAfterTimeout: false)
        check(early.phase != .unavailable && early.phase != .recording && early.armed, "release before timeout did not keep a finished take on a live engine")
        check(early.clips >= 2 && early.previousClip, "early release lost clips")

        let earlySilent = await failedRestart(check, samples: false, releaseAfterTimeout: false)
        check(earlySilent.phase != .recording && earlySilent.armed, "silent release before timeout resumed or dropped the engine")
        check(earlySilent.clips == 1, "silent early release invented a clip")
    }

    struct RecoveryResult {
        var phase: MicTester.Phase
        var armed: Bool
        var recordRequested: Bool
        var clips: Int
        var previousClip: Bool
    }

    @MainActor
    static func failedRestart(_ check: (Bool, String) -> Void, samples: Bool, releaseAfterTimeout: Bool) async -> RecoveryResult {
        let backend = FakeAudio()
        let folder = tempFolder()
        let previous = writeClip(in: folder)
        let timeout: TimeInterval = releaseAfterTimeout ? 0.2 : 2
        let tester = MicTester(folder: folder, audio: backend.audio(), operationTimeout: timeout)
        tester.setArmed(true)
        check(await pump { tester.phase == .ready }, "recovery setup did not arm")
        tester.siri(pressed: true)
        if samples, let buffer = loudBuffer(), backend.taps.count == 1 {
            backend.taps[0](buffer, 0.5, 0.5)
            _ = await pump { tester.levels.last == 1 }
        }
        backend.blockStop = true
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: backend.engine)
        check(await pump { backend.stops == 1 }, "recovery restart did not stop")
        if releaseAfterTimeout {
            check(await pump { tester.phase == .unavailable }, "blocked restart did not time out")
            tester.siri(pressed: false)
            check(tester.phase == .unavailable, "saving the take cleared recovery")
            backend.blockStop = false
            backend.stopRelease.signal()
            try? await Task.sleep(nanoseconds: 150_000_000)
            check(tester.phase == .unavailable && !tester.armed, "late completion turned a failed restart into success")
            let clips = tester.clips.count
            tester.setArmed(true)
            check(await pump { tester.phase == .ready && tester.armed }, "explicit retry after a failed restart did not arm")
            check(tester.clips.count == clips, "retry dropped the saved take")
        } else {
            tester.siri(pressed: false)
            backend.blockStop = false
            backend.stopRelease.signal()
            check(await pump { tester.armed }, "release before timeout did not bring the engine back")
            check(tester.phase != .recording, "release before completion started a new take")
        }
        return RecoveryResult(phase: tester.phase, armed: tester.armed, recordRequested: tester.recordRequested,
                              clips: tester.clips.count, previousClip: previous.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
    }

    /// A press routed like AppDelegate during a restart records only if it is still held when the engine is ready.
    @MainActor
    static func pressDuringRestart(_ check: (Bool, String) -> Void) async {
        let held = await restartFromHeard(check)
        let hotkey = route(held, holding: true)
        check(!hotkey, "pending sound check sent a dictation key")
        check(!held.tester.armed && held.tester.recordRequested, "restart reported a running engine")
        heldBackendRelease(held)
        check(await pump { held.tester.phase == .recording }, "held press during restart did not record")

        let released = await restartFromHeard(check)
        _ = route(released, holding: true)
        _ = route(released, holding: false)
        heldBackendRelease(released)
        check(await pump { released.tester.armed }, "restart after an early release did not become ready")
        check(released.tester.phase != .recording, "release before completion still recorded")

        let startup = FakeAudio()
        startup.blockStart = true
        let starting = makeTester(startup)
        starting.setArmed(true)
        check(await pump { startup.starts == 1 }, "first start did not begin")
        let startupHotkey = route(starting, backend: startup, holding: true)
        check(!startupHotkey, "first start sent a dictation key while Record was requested")
        startup.blockStart = false
        startup.startRelease.signal()
        check(await pump { starting.phase == .ready && starting.armed }, "first start did not become ready")
        check(starting.phase != .recording, "first start recorded without a press on a running engine")

        check(!SoundCheckRoute.siriEdge(holding: true, recordRequested: true, appActive: false, windowVisible: true).notifyTester,
              "sound check owns input while Wand is inactive")
        check(SoundCheckRoute.siriEdge(holding: true, recordRequested: false, appActive: true, windowVisible: true).sendHotkey,
              "dictation stayed suppressed after Record was turned off")
        check(SoundCheckRoute.siriEdge(holding: false, recordRequested: false, appActive: false, windowVisible: false).notifyTester,
              "release was not delivered to the tester")
    }

    fileprivate struct HeldRestart {
        var tester: MicTester
        var backend: FakeAudio
    }

    @MainActor
    fileprivate static func restartFromHeard(_ check: (Bool, String) -> Void) async -> HeldRestart {
        let backend = FakeAudio()
        let tester = makeTester(backend)
        tester.setArmed(true)
        check(await pump { tester.phase == .ready && backend.taps.count == 1 }, "heard setup did not arm")
        tester.siri(pressed: true)
        if let buffer = loudBuffer() {
            backend.taps[0](buffer, 0.5, 0.5)
            _ = await pump { tester.levels.last == 1 }
        }
        tester.siri(pressed: false)
        check(tester.phase == .heard, "voiced take was not saved")
        backend.blockStop = true
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: backend.engine)
        check(await pump { backend.stops == 1 }, "heard restart did not stop")
        return HeldRestart(tester: tester, backend: backend)
    }

    @MainActor
    fileprivate static func route(_ held: HeldRestart, holding: Bool) -> Bool {
        route(held.tester, backend: held.backend, holding: holding)
    }

    @MainActor
    fileprivate static func route(_ tester: MicTester, backend: FakeAudio, holding: Bool) -> Bool {
        let edge = SoundCheckRoute.siriEdge(holding: holding, recordRequested: tester.recordRequested,
                                            appActive: true, windowVisible: true)
        if edge.notifyTester { tester.siri(pressed: holding) }
        _ = backend
        return edge.sendHotkey
    }

    fileprivate static func heldBackendRelease(_ held: HeldRestart) {
        held.backend.blockStop = false
        held.backend.stopRelease.signal()
    }

    @MainActor
    fileprivate static func makeTester(_ backend: FakeAudio) -> MicTester {
        MicTester(folder: tempFolder(), audio: backend.audio(), operationTimeout: 2)
    }

    @MainActor
    static func mainResponds() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        return true
    }

    @MainActor
    static func pump(seconds: TimeInterval = 2, until condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return condition()
    }
}

private final class Watch: @unchecked Sendable {
    var responsive: Bool?
}

@MainActor
private func armWatch(_ entered: DispatchSemaphore, _ release: DispatchSemaphore) -> Watch {
    let watch = Watch()
    DispatchQueue.global().async {
        guard entered.wait(timeout: DispatchTime.now() + 2) == .success else {
            watch.responsive = false
            return
        }
        let beat = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { beat.signal() }
        if beat.wait(timeout: DispatchTime.now() + 0.5) == .success {
            watch.responsive = true
        } else {
            watch.responsive = false
            release.signal()
        }
    }
    return watch
}

private func tempFolder() -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wand-soundcheck-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func loudBuffer() -> AVAudioPCMBuffer? {
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64) else { return nil }
    buffer.frameLength = 64
    if let samples = buffer.floatChannelData?[0] {
        for index in 0..<Int(buffer.frameLength) { samples[index] = 0.5 }
    }
    return buffer
}

private func writeClip(in folder: URL) -> URL? {
    let url = folder.appendingPathComponent("keep.wav")
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48),
          let file = try? AVAudioFile(forWriting: url, settings: format.settings) else { return nil }
    buffer.frameLength = 48
    do {
        try file.write(from: buffer)
        return url
    } catch {
        return nil
    }
}

private final class FakeEngine: NSObject, SoundCheckEngine {
    let sampleRate: Double = 48_000
    var configurationObject: AnyObject { self }
    var isRunning = true
    var onStop: () -> Void = {}
    func stop() { onStop() }
}

private final class FakeAudio: @unchecked Sendable {
    let lookupEntered = DispatchSemaphore(value: 0)
    let lookupRelease = DispatchSemaphore(value: 0)
    let startEntered = DispatchSemaphore(value: 0)
    let startRelease = DispatchSemaphore(value: 0)
    let stopEntered = DispatchSemaphore(value: 0)
    let stopRelease = DispatchSemaphore(value: 0)
    var blockLookup = false
    var blockStart = false
    var blockStop = false
    var lookups = 0
    var starts = 0
    var stops = 0
    var device: AudioDeviceID? = 1
    var permission: AVAuthorizationStatus = .authorized
    var permissionCallback: ((Bool) -> Void)?
    var engine: FakeEngine?
    var taps: [(AVAudioPCMBuffer?, Float, Float) -> Void] = []

    func audio() -> SoundCheckAudio {
        SoundCheckAudio(
            permission: { [self] in permission },
            requestPermission: { [self] callback in permissionCallback = callback },
            lookupDevice: { [self] _ in
                lookups += 1
                if blockLookup {
                    lookupEntered.signal()
                    lookupRelease.wait()
                }
                return device
            },
            start: { [self] _, tap in
                taps.append(tap)
                starts += 1
                let engine = FakeEngine()
                engine.onStop = { [self] in
                    stops += 1
                    if blockStop {
                        stopEntered.signal()
                        stopRelease.wait()
                    }
                }
                self.engine = engine
                if blockStart {
                    startEntered.signal()
                    startRelease.wait()
                }
                return engine
            }
        )
    }
}
