import AppKit
import Foundation

/// Logical hold transitions (`onChange`, `isHolding`) are not event delivery.
/// Event coverage is captured `CGEventPost` calls from the real `post` path.
/// The capture dylib swallows those calls, so nothing is delivered to other apps.
/// Hardware gap: this does not attach a Siri Remote or track a real menu.

struct Posted {
    var type: UInt32
    var key: Int
    var repeatFlag: Int
    var flags: UInt64
}

var failures: [String] = []

func check(_ condition: Bool, _ message: String) {
    if condition { print("ok: \(message)") }
    else { failures.append(message); fputs("FAIL: \(message)\n", stderr) }
}

func capturePath() -> String {
    ProcessInfo.processInfo.environment["WAND_INPUT_CAPTURE"] ?? ""
}

func captureText() -> String {
    let path = capturePath()
    guard !path.isEmpty else { return "" }
    return (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
}

func requireCapture() {
    let text = captureText()
    if text.contains("ready") { return }
    fputs("capture interpose is not active; refusing to post key events\n", stderr)
    exit(2)
}

func posted() -> [Posted] {
    captureText().split(separator: "\n").compactMap { line in
        let parts = line.split(separator: " ")
        guard parts.first == "post" else { return nil }
        var type: UInt32 = 0, key = 0, repeatFlag = 0
        var flags: UInt64 = 0
        for part in parts.dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            switch pair[0] {
            case "type": type = UInt32(pair[1]) ?? 0
            case "key": key = Int(pair[1]) ?? 0
            case "repeat": repeatFlag = Int(pair[1]) ?? 0
            case "flags": flags = UInt64(pair[1], radix: 16) ?? 0
            default: break
            }
        }
        return Posted(type: type, key: key, repeatFlag: repeatFlag, flags: flags)
    }
}

func describe(_ events: [Posted]) -> String {
    events.map {
        "type=\($0.type) key=\($0.key) repeat=\($0.repeatFlag) flags=\(String($0.flags, radix: 16))"
    }.joined(separator: "; ")
}

/// AppKit runs menu tracking and window resize in this mode, and adds it to the
/// common-mode set. A bare executable has to add it itself.
func enableTrackingMode() {
    CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(rawValue: RunLoop.Mode.eventTracking.rawValue as CFString))
}

func runMode(_ mode: RunLoop.Mode, for seconds: TimeInterval) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.main.run(mode: mode, before: min(deadline, Date().addingTimeInterval(0.02)))
    }
}

func runTracking(for seconds: TimeInterval) { runMode(.eventTracking, for: seconds) }

/// Default-mode timers (the old safety timer) only fire on the default slice.
/// Common-mode timers also fire on the tracking slice.
func runBoth(for seconds: TimeInterval) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.main.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.02)))
        RunLoop.main.run(mode: .eventTracking, before: min(deadline, Date().addingTimeInterval(0.02)))
    }
}

func repoRoot() -> String {
    let cwd = FileManager.default.currentDirectoryPath
    if FileManager.default.fileExists(atPath: cwd + "/Sources/WandApp/Remote/RemoteButtons.swift") { return cwd }
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<6 {
        url.deleteLastPathComponent()
        if FileManager.default.fileExists(atPath: url.path + "/Sources/WandApp/Remote/RemoteButtons.swift") {
            return url.path
        }
    }
    return cwd
}

func source(_ relative: String) -> String {
    (try? String(contentsOfFile: repoRoot() + "/" + relative, encoding: .utf8)) ?? ""
}

let rightControlKey = 62
let returnKey = 36
let controlFlag = CGEventFlags.maskControl.rawValue

func isControlDown(_ event: Posted) -> Bool {
    event.type == CGEventType.flagsChanged.rawValue && event.key == rightControlKey
        && event.flags & controlFlag != 0
}

func isControlUp(_ event: Posted) -> Bool {
    event.type == CGEventType.flagsChanged.rawValue && event.key == rightControlKey
        && event.flags & controlFlag == 0
}

func withHotkey(_ body: () -> Void) {
    let key = Hotkey.defaultsKey
    let previous = UserDefaults.standard.string(forKey: key)
    UserDefaults.standard.set(Hotkey.rightControl.rawValue, forKey: key)
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
    body()
}

func freshRemapper() -> KeyRemapper {
    let suite = "dev.vibest.wand.input-regression"
    let store = UserDefaults(suiteName: suite) ?? .standard
    store.removePersistentDomain(forName: suite)
    let mappings = KeyMappings(store: store)
    return KeyRemapper(mappings: mappings)
}

func cleanupRemapperDefaults() {
    let suite = "dev.vibest.wand.input-regression"
    UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    let plist = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/\(suite).plist")
    try? FileManager.default.removeItem(at: plist)
}

func keyDowns(_ events: [Posted], repeatFlag: Int? = nil) -> [Posted] {
    events.filter {
        $0.type == CGEventType.keyDown.rawValue && $0.key == returnKey
            && (repeatFlag == nil || $0.repeatFlag == repeatFlag)
    }
}

func keyUps(_ events: [Posted]) -> [Posted] {
    events.filter { $0.type == CGEventType.keyUp.rawValue && $0.key == returnKey }
}

func runLoopEvidence() {
    print("-- run loop (not key events) --")
    var defaultFired = false
    let stuck = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { _ in defaultFired = true }
    runTracking(for: 0.2)
    stuck.invalidate()
    check(!defaultFired, "run loop: default-mode timer stays silent during event tracking")

    var fired = 0
    let repeating = InputScheduling.schedule(after: 0.05, repeats: true) { _ in fired += 1 }
    runTracking(for: 0.2)
    check(fired >= 1, "run loop: common-mode timer fires during event tracking")
    let beforeCleanup = fired
    repeating.invalidate()
    runTracking(for: 0.2)
    check(fired == beforeCleanup, "run loop: invalidate stops a common-mode timer")
    check(InputScheduling.runLoopMode == .common, "run loop: HID mode constant is common")
}

func keyRemapperEvents() {
    print("-- KeyRemapper event delivery during event tracking --")
    print("note: system keyRepeatDelay=\(NSEvent.keyRepeatDelay) keyRepeatInterval=\(NSEvent.keyRepeatInterval); not modified")
    let delay = NSEvent.keyRepeatDelay
    let interval = NSEvent.keyRepeatInterval
    let wait = delay + max(interval, 0.05) + 0.35
    let remapper = freshRemapper()
    defer { cleanupRemapperDefaults() }

    var mark = posted().count
    remapper.update([.select])
    var slice = Array(posted().dropFirst(mark))
    check(keyDowns(slice, repeatFlag: 0).count == 1 && keyDowns(slice, repeatFlag: 1).isEmpty,
          "event: select press captured one non-repeating Return down, got \(describe(slice))")

    remapper.update([])
    slice = Array(posted().dropFirst(mark))
    check(keyUps(slice).count == 1, "event: key-up before the delay captured Return up, got \(describe(slice))")
    let afterEarlyUp = posted().count
    runTracking(for: wait)
    slice = Array(posted().dropFirst(afterEarlyUp))
    check(slice.isEmpty, "event: key-up invalidated the delay timer during tracking, got \(describe(slice))")

    mark = posted().count
    remapper.update([.select])
    runTracking(for: wait)
    slice = Array(posted().dropFirst(mark))
    check(!keyDowns(slice, repeatFlag: 1).isEmpty,
          "event: delay and repeat fired during event tracking, got \(describe(slice))")
    let repeatingCount = posted().count
    remapper.update([])
    slice = Array(posted().dropFirst(repeatingCount))
    check(keyUps(slice).count == 1, "event: button key-up captured Return up, got \(describe(slice))")
    let afterKeyUp = posted().count
    runTracking(for: max(interval, 0.05) * 3 + 0.25)
    slice = Array(posted().dropFirst(afterKeyUp))
    check(slice.isEmpty, "event: button key-up stopped repeats during tracking, got \(describe(slice))")

    mark = posted().count
    remapper.update([.select])
    runTracking(for: wait)
    check(!keyDowns(Array(posted().dropFirst(mark)), repeatFlag: 1).isEmpty, "event: repeat armed again before releaseAll")
    let beforeReleaseAll = posted().count
    remapper.releaseAll()
    slice = Array(posted().dropFirst(beforeReleaseAll))
    check(keyUps(slice).count == 1, "event: releaseAll captured Return up, got \(describe(slice))")
    let afterReleaseAll = posted().count
    runTracking(for: max(interval, 0.05) * 3 + 0.25)
    slice = Array(posted().dropFirst(afterReleaseAll))
    check(slice.isEmpty, "event: releaseAll stopped repeats during tracking, got \(describe(slice))")
}

struct LatchObservation {
    var logical: [Bool]
    var holdingAfterSafety: Bool
    var safetyReleased: Bool
    var repressed: Bool
    var downs: Int
    var ups: Int
    var events: [Posted]
}

func observeLatch(loop: String) -> LatchObservation {
    let hold = DictationHold()
    hold.safetyInterval = 0.12
    var logical: [Bool] = []
    hold.onChange = { logical.append($0) }
    let start = posted().count
    hold.siri(pressed: true)
    hold.siri(pressed: true)
    if loop == "both" { runBoth(for: 0.4) } else { runTracking(for: 0.4) }
    let safetyReleased = !hold.isHolding && logical == [true, false]
    let beforeReport = posted().count
    let holdingBeforeReport = hold.isHolding
    hold.siri(pressed: true)
    let events = Array(posted().dropFirst(start))
    let repressed = hold.isHolding || posted().count != beforeReport || logical.count != 2
    return LatchObservation(logical: logical, holdingAfterSafety: holdingBeforeReport,
                            safetyReleased: safetyReleased, repressed: repressed,
                            downs: events.filter(isControlDown).count, ups: events.filter(isControlUp).count,
                            events: events)
}

func printLatch(_ label: String, _ observed: LatchObservation) {
    print("logical[\(label)]: onChange=\(observed.logical) holdingAfterSafety=\(observed.holdingAfterSafety)")
    print("event[\(label)]: downs=\(observed.downs) ups=\(observed.ups) \(describe(observed.events))")
}

func latchCheck() -> Int32 {
    requireCapture()
    enableTrackingMode()
    var code: Int32 = 0
    withHotkey {
        let observed = observeLatch(loop: "both")
        printLatch("latch-only", observed)
        if !observed.safetyReleased {
            print("LATCH_CHECK fail: safety timer did not release before the next report")
            code = 1
            return
        }
        if observed.repressed || observed.downs != 1 || observed.ups != 1 {
            print("LATCH_CHECK fail: next report re-pressed the hotkey while Siri was still down")
            code = 1
            return
        }
        print("LATCH_CHECK pass")
    }
    return code
}

func fixedHoldEvidence() {
    print("-- Siri hold: logical transitions and captured events are separate --")
    let tracked = observeLatch(loop: "tracking")
    printLatch("tracking", tracked)
    check(tracked.logical == [true, false], "logical: press then safety release is [true, false], ignoring the extra report")
    check(tracked.safetyReleased, "logical: safety release ran during event tracking")
    check(!tracked.repressed, "logical: extra report while Siri is still down does not start another hold")
    check(tracked.downs == 1 && tracked.ups == 1,
          "event: one hotkey down and one up across press, ignored report, and safety release; got \(describe(tracked.events))")
    check(!tracked.repressed && tracked.downs == 1,
          "event: extra report while Siri is still down did not post another hotkey down")

    let hold = DictationHold()
    hold.safetyInterval = 0.12
    var logical: [Bool] = []
    hold.onChange = { logical.append($0) }
    hold.siri(pressed: true)
    runTracking(for: 0.4)
    let beforeRelease = posted().count
    hold.siri(pressed: false)
    check(logical == [true, false] && posted().count == beforeRelease,
          "logical/event: real release after safety adds no hold and no post")
    let beforeNext = posted().count
    hold.siri(pressed: true)
    check(hold.isHolding && logical == [true, false, true], "logical: press works again after a real release")
    check(posted().dropFirst(beforeNext).filter(isControlDown).count == 1,
          "event: press after a real release captured one hotkey down")
    hold.siri(pressed: false)

    hold.siri(pressed: true)
    runTracking(for: 0.4)
    hold.release()
    let beforeReset = posted().count
    hold.siri(pressed: true)
    check(hold.isHolding && logical == [true, false, true, false, true, false, true],
          "logical: disconnect/reset allows the next press without a release edge")
    check(posted().dropFirst(beforeReset).filter(isControlDown).count == 1,
          "event: press after release() captured one hotkey down")
    let beforeResetUp = posted().count
    hold.release()
    check(posted().dropFirst(beforeResetUp).filter(isControlUp).count == 1,
          "event: release() captured the hotkey up")

    hold.safetyInterval = 0.15
    hold.siri(pressed: true)
    hold.siri(pressed: false)
    hold.safetyInterval = 10
    hold.siri(pressed: true)
    runTracking(for: 0.35)
    check(hold.isHolding && logical.last == true, "logical: invalidated safety timer does not drop the next press")
    hold.release()
}

func sourceLocks() {
    print("-- source locks (not behavioral coverage) --")
    let buttons = source("Sources/WandApp/Remote/RemoteButtons.swift")
    let remapper = source("Sources/WandApp/Mapping/KeyRemapper.swift")
    let holdSource = source("Sources/WandApp/Dictation/DictationHold.swift")
    check(buttons.contains("InputScheduling.runLoopMode"), "source lock: HID manager uses the shared mode")
    check(!buttons.contains("defaultMode"), "source lock: HID manager is not on the default mode")
    check(!remapper.contains("scheduledTimer"), "source lock: key repeat does not use scheduledTimer")
    check(!holdSource.contains("scheduledTimer"), "source lock: production safety timer does not use scheduledTimer")
}

func run() -> Int32 {
    requireCapture()
    enableTrackingMode()
    print("note: hardware gap: no Siri Remote and no real menu tracking; HID delivery during tracking was not run")
    runLoopEvidence()
    keyRemapperEvents()
    withHotkey { fixedHoldEvidence() }
    sourceLocks()
    if failures.isEmpty {
        print("PASS wand input scheduling regression")
        return 0
    }
    return 1
}

@main
enum WandInputSchedulingRegression {
    static func main() {
        if CommandLine.arguments.contains("--latch-only") { exit(latchCheck()) }
        exit(run())
    }
}
