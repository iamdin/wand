import CoreBluetooth
import Foundation

/// Cancel/restart regression. Compiled against Tests/PairingSupport, not the CoreBluetooth framework.
///   Tests/run-RemotePairingCancelRestartRegression.sh

private struct ScheduledTimeout {
    let delay: TimeInterval
    let work: DispatchWorkItem
    let fire: () -> Void
}

private final class FakePeripheral: CBPeripheral {
    var serviceDiscovers = 0
    var charDiscovers = 0
    var reads = 0
    override func discoverServices(_ serviceUUIDs: [CBUUID]?) { serviceDiscovers += 1 }
    override func discoverCharacteristics(_ characteristicUUIDs: [CBUUID]?, for service: CBService) { charDiscovers += 1 }
    override func readValue(for characteristic: CBCharacteristic) { reads += 1 }
}

private final class FakeCentral: CBCentralManager {
    var scans = 0
    var stops = 0
    var connects = 0
    var cancels = 0
    var delegateReadyAtConnect = false
    weak var expectedDelegate: AnyObject?
    override func scanForPeripherals(withServices serviceUUIDs: [CBUUID]?, options: [String: Any]?) { scans += 1 }
    override func stopScan() { stops += 1 }
    override func connect(_ peripheral: CBPeripheral, options: [String: Any]?) {
        connects += 1
        delegateReadyAtConnect = peripheral.delegate === expectedDelegate
    }
    override func cancelPeripheralConnection(_ peripheral: CBPeripheral) { cancels += 1 }
}

private final class Capture {
    var centrals: [FakeCentral] = []
    var timeouts: [ScheduledTimeout] = []
}

private var failures: [String] = []

private func check(_ condition: Bool, _ message: String) {
    if !condition { failures.append(message) }
}

private func describe(_ state: RemotePairing.State) -> String {
    switch state {
    case .idle: return "idle"
    case .bluetoothOff: return "bluetoothOff"
    case .unauthorized: return "unauthorized"
    case .scanning: return "scanning"
    case .connecting(let rssi): return "connecting(\(rssi))"
    case .reading: return "reading"
    case .bonded: return "bonded"
    case .failed(let message): return "failed(\(message))"
    }
}

private let advertisement: [String: Any] = [
    CBAdvertisementDataManufacturerDataKey: Data([0x4C, 0x00, 0x07, 0x10, 0x02, 0x15, 0x03]),
    CBAdvertisementDataIsConnectable: true,
]

private func makePairing(_ capture: Capture) -> RemotePairing {
    RemotePairing(
        makeCentral: { delegate, queue in
            let central = FakeCentral(delegate: delegate, queue: queue)
            capture.centrals.append(central)
            return central
        },
        schedule: { delay, work, fire in
            capture.timeouts.append(ScheduledTimeout(delay: delay, work: work, fire: fire))
        }
    )
}

private func service(readable: Int) -> CBService {
    CBService(characteristics: (0..<readable).map { _ in
        CBCharacteristic(uuid: CBUUID(string: "2A25"), properties: .read, value: Data([0x41]))
    })
}

private func discover(_ pairing: RemotePairing, _ central: FakeCentral, _ peer: FakePeripheral) {
    central.expectedDelegate = pairing
    let connects = central.connects
    pairing.centralManager(central, didDiscover: peer, advertisementData: advertisement, rssi: NSNumber(value: -40))
    guard central.connects == connects + 1 else { return }
    check(central.delegateReadyAtConnect, "connect ran before peripheral.delegate was set")
    check(peer.delegate === pairing, "peripheral.delegate was not RemotePairing")
}

private func openReading(_ pairing: RemotePairing, _ capture: Capture) -> (FakeCentral, FakePeripheral) {
    pairing.start()
    let central = capture.centrals.last!
    central.state = .poweredOn
    pairing.centralManagerDidUpdateState(central)
    let found = FakePeripheral()
    discover(pairing, central, found)
    pairing.centralManager(central, didConnect: found)
    found.services = [service(readable: 1)]
    pairing.peripheral(found, didDiscoverServices: nil)
    pairing.peripheral(found, didDiscoverCharacteristicsFor: found.services![0], error: nil)
    return (central, found)
}

private func staleConnectionTimeoutDoesNotFailRestart() {
    let capture = Capture()
    let pairing = makePairing(capture)
    pairing.start()
    let central = capture.centrals[0]
    central.state = .poweredOn
    pairing.centralManagerDidUpdateState(central)
    let first = FakePeripheral()
    discover(pairing, central, first)
    let old = capture.timeouts.last!
    check(old.delay == 20, "connection timeout delay was \(old.delay), expected 20")
    first.state = .connected
    pairing.cancel()
    check(central.cancels == 1, "cancel did not drop the in-flight connection")
    check(first.delegate == nil, "cancel left the peripheral delegate set")
    pairing.start()
    let restarted = capture.centrals[1]
    restarted.state = .poweredOn
    pairing.centralManagerDidUpdateState(restarted)
    discover(pairing, restarted, FakePeripheral())
    check(pairing.state == .connecting(rssi: -40), "restart did not reach connecting: \(describe(pairing.state))")
    old.fire()
    check(pairing.state == .connecting(rssi: -40), "stale connection timeout changed new attempt to \(describe(pairing.state))")
    check(old.work.isCancelled, "connection timeout was not cancelled on cancel/restart")
    capture.timeouts.last!.fire()
    if case .failed = pairing.state {} else {
        failures.append("current connection timeout left state \(describe(pairing.state))")
    }
}

private func staleReadTimeoutDoesNotBondRestart() {
    let capture = Capture()
    let pairing = makePairing(capture)
    _ = openReading(pairing, capture)
    let old = capture.timeouts.last!
    check(old.delay == 5, "read timeout delay was \(old.delay), expected 5")
    pairing.cancel()
    _ = openReading(pairing, capture)
    check(pairing.state == .reading, "restart did not reach reading: \(describe(pairing.state))")
    old.fire()
    check(pairing.state == .reading, "stale read timeout changed new attempt to \(describe(pairing.state))")
    check(old.work.isCancelled, "read timeout was not cancelled on cancel/restart")
    capture.timeouts.last!.fire()
    check(pairing.state == .bonded, "current read timeout did not bond this attempt: \(describe(pairing.state))")
}

private func staleScanTimeoutDoesNotFailRestart() {
    let capture = Capture()
    let pairing = makePairing(capture)
    pairing.start()
    let old = capture.timeouts.last!
    check(old.delay == RemotePairing.scanTimeout, "scan timeout delay was \(old.delay)")
    pairing.cancel()
    pairing.start()
    check(pairing.state == .scanning, "restart did not scan: \(describe(pairing.state))")
    old.fire()
    check(pairing.state == .scanning, "stale scan timeout changed new attempt to \(describe(pairing.state))")
    check(old.work.isCancelled, "scan timeout was not cancelled")
    old.work.perform()
    check(pairing.state == .scanning, "cancelled scan work item changed new attempt to \(describe(pairing.state))")
}

private func staleCentralCallbacksDoNotAffectRestart() {
    let capture = Capture()
    let pairing = makePairing(capture)
    pairing.start()
    let oldCentral = capture.centrals[0]
    let oldPeer = FakePeripheral()
    pairing.cancel()
    pairing.start()
    let current = capture.centrals[1]
    check(pairing.state == .scanning, "expected scanning, got \(describe(pairing.state))")

    oldCentral.state = .poweredOff
    pairing.centralManagerDidUpdateState(oldCentral)
    check(pairing.state == .scanning, "stale poweredOff changed new attempt to \(describe(pairing.state))")
    pairing.centralManager(oldCentral, didFailToConnect: oldPeer, error: nil)
    check(pairing.state == .scanning, "stale didFailToConnect changed new attempt to \(describe(pairing.state))")
    pairing.centralManager(oldCentral, didConnect: oldPeer)
    check(pairing.state == .scanning, "stale didConnect changed new attempt to \(describe(pairing.state))")
    discover(pairing, oldCentral, oldPeer)
    check(pairing.state == .scanning, "stale didDiscover changed new attempt to \(describe(pairing.state))")

    current.state = .poweredOff
    pairing.centralManagerDidUpdateState(current)
    check(pairing.state == .bluetoothOff, "current poweredOff left state \(describe(pairing.state))")
}

private func peripheralCallbacksOutsideReadingDoNotFinishAttempt() {
    let capture = Capture()
    let pairing = makePairing(capture)
    pairing.start()
    let central = capture.centrals[0]
    central.state = .poweredOn
    pairing.centralManagerDidUpdateState(central)
    let found = FakePeripheral()
    discover(pairing, central, found)
    check(pairing.state == .connecting(rssi: -40), "expected connecting, got \(describe(pairing.state))")
    found.services = [service(readable: 1)]
    pairing.peripheral(found, didDiscoverServices: nil)
    pairing.peripheral(found, didDiscoverCharacteristicsFor: found.services![0], error: nil)
    pairing.peripheral(found, didUpdateValueFor: found.services![0].characteristics![0], error: nil)
    check(found.charDiscovers == 0, "services callback outside reading discovered characteristics")
    check(found.reads == 0, "characteristics callback outside reading issued a read")
    check(pairing.state == .connecting(rssi: -40), "peripheral callback outside reading changed state to \(describe(pairing.state))")
}

private func stalePeripheralCallbacksDoNotFinishNewRead() {
    let capture = Capture()
    let pairing = makePairing(capture)
    pairing.start()
    let central = capture.centrals[0]
    central.state = .poweredOn
    pairing.centralManagerDidUpdateState(central)
    let oldPeer = FakePeripheral()
    discover(pairing, central, oldPeer)
    pairing.cancel()

    let current = openReading(pairing, capture)
    check(pairing.state == .reading, "expected reading, got \(describe(pairing.state))")
    let staleValue = CBCharacteristic(uuid: CBUUID(string: "2A25"), properties: .read, value: Data([0x41]))
    pairing.peripheral(oldPeer, didUpdateValueFor: staleValue, error: nil)
    pairing.peripheral(oldPeer, didDiscoverServices: nil)
    pairing.peripheral(oldPeer, didDiscoverCharacteristicsFor: service(readable: 0), error: nil)
    pairing.centralManager(central, didDisconnectPeripheral: oldPeer, error: nil)
    check(pairing.state == .reading, "stale peripheral/disconnect callback changed new attempt to \(describe(pairing.state))")

    pairing.peripheral(current.1, didUpdateValueFor: current.1.services![0].characteristics![0], error: nil)
    check(pairing.state == .bonded, "current read did not bond: \(describe(pairing.state))")
}

private func currentDisconnectDuringReadingBonds() {
    let capture = Capture()
    let pairing = makePairing(capture)
    let current = openReading(pairing, capture)
    pairing.centralManager(current.0, didDisconnectPeripheral: current.1, error: nil)
    check(pairing.state == .bonded, "current disconnect did not bond: \(describe(pairing.state))")
}

private func currentFailurePathsStillStopThisAttempt() {
    let capture = Capture()
    let pairing = makePairing(capture)
    pairing.start()
    let central = capture.centrals[0]
    central.state = .unauthorized
    pairing.centralManagerDidUpdateState(central)
    check(pairing.state == .unauthorized, "unauthorized left state \(describe(pairing.state))")
    check(central.scans == 0, "unauthorized still scanned")

    let box = Capture()
    let failing = makePairing(box)
    failing.start()
    let radio = box.centrals[0]
    radio.state = .poweredOn
    failing.centralManagerDidUpdateState(radio)
    let found = FakePeripheral()
    discover(failing, radio, found)
    failing.centralManager(radio, didFailToConnect: found, error: nil)
    if case .failed = failing.state {} else {
        failures.append("current didFailToConnect left state \(describe(failing.state))")
    }
}

@main
private struct RemotePairingCancelRestartRegression {
    static func main() {
        staleConnectionTimeoutDoesNotFailRestart()
        staleReadTimeoutDoesNotBondRestart()
        staleScanTimeoutDoesNotFailRestart()
        staleCentralCallbacksDoNotAffectRestart()
        peripheralCallbacksOutsideReadingDoNotFinishAttempt()
        stalePeripheralCallbacksDoNotFinishNewRead()
        currentDisconnectDuringReadingBonds()
        currentFailurePathsStillStopThisAttempt()
        if failures.isEmpty {
            print("ok")
        } else {
            failures.forEach { fputs("FAIL: \($0)\n", stderr) }
            exit(1)
        }
    }
}
