import CoreBluetooth
import Foundation

/// Pairs a Siri Remote that is in pairing mode (Back + Volume Up held 5 s).
///
/// The remote advertises no name and rotates its identifier, so it is recognised by its Apple
/// proximity-pairing payload: manufacturer data `4C 00 07 <len> 02 <model LE>`. Connecting to it
/// and reading Device Information makes macOS bond it automatically (observed 2026-10-25); the
/// HID interfaces then appear and `RemoteButtons` reports the remote as connected.
final class RemotePairing: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum State: Equatable {
        case idle, bluetoothOff, unauthorized, scanning, connecting(rssi: Int), reading, bonded
        case failed(String)
    }

    /// Apple model IDs that are Siri Remotes. 0x0315 = A2854 (3rd gen, USB-C), matched to its USB PID.
    static let knownModels: Set<UInt16> = [0x0315]
    static let minimumRSSI = -60
    static let scanTimeout: TimeInterval = 180

    var onStateChange: ((State) -> Void)?
    private(set) var state: State = .idle { didSet { if state != oldValue { onStateChange?(state) } } }

    private var central: CBCentralManager?
    private var target: CBPeripheral?
    private var pendingReads = 0
    private var timeoutWork: DispatchWorkItem?
    private var attempt = 0
    private let makeCentral: (CBCentralManagerDelegate, DispatchQueue) -> CBCentralManager
    private let schedule: (TimeInterval, DispatchWorkItem, @escaping () -> Void) -> Void

    override init() {
        self.makeCentral = { delegate, queue in CBCentralManager(delegate: delegate, queue: queue) }
        self.schedule = { delay, work, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        super.init()
    }

    /// Regression seam: a stand-in central and captured timeouts, so tests never create a live central.
    init(makeCentral: @escaping (CBCentralManagerDelegate, DispatchQueue) -> CBCentralManager,
         schedule: @escaping (TimeInterval, DispatchWorkItem, @escaping () -> Void) -> Void) {
        self.makeCentral = makeCentral
        self.schedule = schedule
        super.init()
    }

    func start() {
        guard central == nil else { return }
        attempt += 1
        state = .scanning
        central = makeCentral(self, .main)
        arm(Self.scanTimeout) { pairing in
            guard pairing.state == .scanning else { return }
            pairing.stop(final: .failed(L("No remote in pairing mode was found. Hold Back + Volume Up for 5 seconds and try again.")))
        }
    }

    func cancel() { stop(final: .idle) }

    private func arm(_ delay: TimeInterval, _ body: @escaping (RemotePairing) -> Void) {
        timeoutWork?.cancel()
        let attempt = self.attempt
        let fire = { [weak self] in
            guard let self, self.attempt == attempt else { return }
            body(self)
        }
        let work = DispatchWorkItem(block: fire)
        timeoutWork = work
        schedule(delay, work, fire)
    }

    private func stop(final: State) {
        attempt += 1
        timeoutWork?.cancel()
        timeoutWork = nil
        pendingReads = 0
        let endingCentral = central
        let endingTarget = target
        // Drop identity before teardown so a callback from cancel cannot finish the next attempt.
        central = nil
        target = nil
        endingTarget?.delegate = nil
        endingCentral?.stopScan()
        if let endingTarget, endingTarget.state != .disconnected {
            endingCentral?.cancelPeripheralConnection(endingTarget)
        }
        state = final
    }

    static func model(in manufacturerData: Data?) -> UInt16? {
        guard let d = manufacturerData, d.count >= 7,
              d[d.startIndex] == 0x4C, d[d.startIndex + 1] == 0x00, d[d.startIndex + 2] == 0x07 else { return nil }
        return UInt16(d[d.startIndex + 5]) | (UInt16(d[d.startIndex + 6]) << 8)
    }

    // MARK: CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .poweredOff: stop(final: .bluetoothOff)
        case .unauthorized: stop(final: .unauthorized)
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, target == nil,
              let model = Self.model(in: advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data),
              Self.knownModels.contains(model),
              advertisementData[CBAdvertisementDataIsConnectable] as? Bool == true,
              RSSI.intValue >= Self.minimumRSSI, RSSI.intValue < 0 else { return }
        AppLog.write(String(format: "pairing: found model 0x%04X rssi %d %@", model, RSSI.intValue, peripheral.identifier.uuidString))
        central.stopScan()
        target = peripheral
        peripheral.delegate = self
        state = .connecting(rssi: RSSI.intValue)
        central.connect(peripheral)
        arm(20) { pairing in
            guard case .connecting = pairing.state else { return }
            pairing.stop(final: .failed(L("Connection timed out. The remote may have left pairing mode; hold Back + Volume Up again.")))
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral === target else { return }
        state = .reading
        peripheral.discoverServices([CBUUID(string: "180A")])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard central === self.central, peripheral === target else { return }
        stop(final: .failed(String(format: L("Connection failed: %@"), error?.localizedDescription ?? L("unknown error"))))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // Our GATT session ending is expected; the system keeps its own bonded connection.
        guard central === self.central, peripheral === target, state == .reading else { return }
        finishBonded()
    }

    // MARK: CBPeripheralDelegate
    // shortcut: a queued callback can still finish a new .reading attempt if CoreBluetooth reuses that CBPeripheral, upgrade if the callback can carry the attempt id

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === target, state == .reading else { return }
        guard let service = peripheral.services?.first else { finishBonded(); return }
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === target, state == .reading else { return }
        let readable = (service.characteristics ?? []).filter { $0.properties.contains(.read) }
        pendingReads = readable.count
        guard pendingReads > 0 else { finishBonded(); return }
        readable.forEach { peripheral.readValue(for: $0) }
        arm(5) { pairing in
            if pairing.state == .reading { pairing.finishBonded() }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === target, state == .reading else { return }
        if characteristic.uuid == CBUUID(string: "2A25"), let v = characteristic.value, let s = String(data: v, encoding: .utf8) {
            AppLog.write("pairing: remote serial \(s.trimmingCharacters(in: .controlCharacters))")
        }
        pendingReads -= 1
        if pendingReads == 0 { finishBonded() }
    }

    private func finishBonded() {
        guard state == .reading else { return }
        stop(final: .bonded)
    }
}
