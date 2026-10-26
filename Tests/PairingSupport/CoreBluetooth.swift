import Foundation

/// Test double for the CoreBluetooth APIs `RemotePairing` calls. The regression runner compiles
/// this as module CoreBluetooth so the test executable never links the system framework.

public enum CBManagerState {
    case unknown, resetting, unsupported, unauthorized, poweredOff, poweredOn
}

public enum CBPeripheralState {
    case disconnected, connecting, connected, disconnecting
}

public struct CBCharacteristicProperties: OptionSet {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let read = CBCharacteristicProperties(rawValue: 0x02)
}

public struct CBUUID: Equatable {
    public let string: String
    public init(string: String) { self.string = string }
}

public let CBAdvertisementDataManufacturerDataKey = "kCBAdvDataManufacturerData"
public let CBAdvertisementDataIsConnectable = "kCBAdvDataIsConnectable"
public let CBCentralManagerScanOptionAllowDuplicatesKey = "kCBScanOptionAllowDuplicates"

public protocol CBCentralManagerDelegate: AnyObject {
    func centralManagerDidUpdateState(_ central: CBCentralManager)
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber)
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral)
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?)
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?)
}

public protocol CBPeripheralDelegate: AnyObject {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?)
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?)
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?)
}

open class CBService {
    open var characteristics: [CBCharacteristic]?
    public init(characteristics: [CBCharacteristic]? = nil) { self.characteristics = characteristics }
}

open class CBCharacteristic {
    open var uuid: CBUUID
    open var properties: CBCharacteristicProperties
    open var value: Data?
    public init(uuid: CBUUID, properties: CBCharacteristicProperties, value: Data? = nil) {
        self.uuid = uuid
        self.properties = properties
        self.value = value
    }
}

open class CBPeripheral {
    open weak var delegate: CBPeripheralDelegate?
    open var identifier = UUID()
    open var state: CBPeripheralState = .disconnected
    open var services: [CBService]?
    public init() {}
    open func discoverServices(_ serviceUUIDs: [CBUUID]?) {}
    open func discoverCharacteristics(_ characteristicUUIDs: [CBUUID]?, for service: CBService) {}
    open func readValue(for characteristic: CBCharacteristic) {}
}

open class CBCentralManager {
    open weak var delegate: CBCentralManagerDelegate?
    open var state: CBManagerState = .unknown
    public init(delegate: CBCentralManagerDelegate?, queue: DispatchQueue?) { self.delegate = delegate }
    open func scanForPeripherals(withServices serviceUUIDs: [CBUUID]?, options: [String: Any]?) {}
    open func stopScan() {}
    open func connect(_ peripheral: CBPeripheral, options: [String: Any]? = nil) {}
    open func cancelPeripheralConnection(_ peripheral: CBPeripheral) {}
}
