import Foundation

// remotemicd — root LaunchDaemon registered by the app through SMAppService.
// Spike stage: enable live HCI, open the packet-logger stream and log packet counts.

let log = DaemonLog()
log.write("started uid=\(getuid()) pid=\(getpid())")
log.write("HCILiveTraces enabled=\(BluetoothDebugPreferences.ensureEnabled())")

let queue = DispatchQueue(label: "dev.remotemic.daemon")
var packets = 0
let stream = HCIStream(queue: queue) { event in
    switch event {
    case .started: log.write("HCI stream started")
    case .packet: packets += 1
    case .failed(let reason): log.write("HCI stream failed: \(reason)")
    }
}
queue.async { stream.start() }

let timer = DispatchSource.makeTimerSource(queue: queue)
timer.schedule(deadline: .now() + 10, repeating: 10)
timer.setEventHandler { log.write("packets=\(packets)") }
timer.resume()

dispatchMain()
