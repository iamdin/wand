import CAudioRing
import Foundation

// wand-helper: root LaunchDaemon registered by Wand.app through SMAppService.
// Start-up makes the machine ready (HCILiveTraces preference, authorization right, HAL driver);
// then VoicePipeline streams bluetoothd's packet logger into the shared audio ring the driver reads.

HelperLog.write("started uid=\(getuid()) pid=\(getpid()) "
    + "HCILiveTraces=\(BluetoothDebugPreferences.ensureLiveTracing()) right=\(AuthorizationRule.ensureDefined())")

var status = StatusFile()
switch DriverInstaller.sync() {
case .upToDate:
    // Do not ask the HAL whether the device is present. That call can block for minutes while
    // coreaudiod is restarting, and treating a hang or error as "missing" SIGTERMs it again.
    HelperLog.write("driver up to date")
case .installed: HelperLog.write("driver installed from \(DriverInstaller.bundledPath); coreaudiod restarted")
case .bundleMissing: HelperLog.write("no driver bundle at \(DriverInstaller.bundledPath); leaving installed driver alone")
case .failed(let reason):
    HelperLog.write("driver install failed: \(reason)")
    status.lastError = "driver install failed"
}
status.driverInstalled = DriverInstaller.isInstalled

guard let ring = wand_ring_open_writer() else {
    HelperLog.write("shared ring open failed: \(String(cString: strerror(errno)))")
    exit(1)
}

let queue = DispatchQueue(label: "dev.vibest.wand.helper")
let pipeline: VoicePipeline
do {
    pipeline = try VoicePipeline(ring: ring, queue: queue, status: status)
} catch {
    HelperLog.write("opus decoder failed: \(error)")
    exit(1)
}
pipeline.start()

let timer = DispatchSource.makeTimerSource(queue: queue)
timer.schedule(deadline: .now() + 0.2, repeating: 0.2)
var ticks = 0
timer.setEventHandler {
    pipeline.tick()
    ticks += 1
    if ticks % 5 == 0 { pipeline.status.write() }
    // The app bundle may be replaced while we run (upgrade); keep the installed driver in sync.
    if ticks % 50 == 0, case .installed = DriverInstaller.sync() {
        HelperLog.write("driver updated from bundle; coreaudiod restarted")
    }
    if ticks % 300 == 0 { HelperLog.write("voiceFrames=\(pipeline.status.voiceFramesTotal) hci=\(pipeline.status.hciConnected)") }
}
timer.resume()

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
termination.setEventHandler {
    pipeline.shutdown()
    exit(0)
}
termination.resume()

dispatchMain()
