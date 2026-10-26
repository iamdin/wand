import Foundation
import IOKit.hid

/// HID input and the key/safety timers share this mode. Default mode does not run while a menu
/// is tracking or a window is resizing, so a key-up would wait until that ends. Callers invalidate
/// timers from `schedule` to take them off the run loop.
enum InputScheduling {
    static let runLoopMode = RunLoop.Mode.common

    static func schedule(after seconds: TimeInterval, repeats: Bool = false, _ block: @escaping (Timer) -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: repeats, block: block)
        RunLoop.main.add(timer, forMode: runLoopMode)
        return timer
    }
}

/// Watches the paired remote's button interface (vendor 0x004C, product 0x0315, usage page 0x0C,
/// usage 0x01) without seizing it, so macOS keeps handling volume/media keys for now.
final class RemoteButtons {
    static let vendorID = 0x004C
    static let productID = 0x0315

    var onButtonsChanged: ((RemoteButton) -> Void)?
    var onConnectionChanged: ((Bool) -> Void)?
    private(set) var buttons: RemoteButton = []
    private(set) var isConnected = false

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var reportBuffers: [IOHIDDevice: UnsafeMutablePointer<UInt8>] = [:]
    private let reportSize = 8

    func start() {
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: Self.vendorID,
            kIOHIDProductIDKey: Self.productID,
            kIOHIDPrimaryUsagePageKey: 0x0C,
            kIOHIDPrimaryUsageKey: 0x01,
        ] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            Unmanaged<RemoteButtons>.fromOpaque(context!).takeUnretainedValue().attach(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            Unmanaged<RemoteButtons>.fromOpaque(context!).takeUnretainedValue().detach(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), InputScheduling.runLoopMode.rawValue as CFString)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        AppLog.write(String(format: "hid manager open=0x%08X", result))
    }

    private func attach(_ device: IOHIDDevice) {
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: reportSize)
        reportBuffers[device] = buffer
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, reportSize, { context, _, _, _, reportID, report, length in
            guard reportID == 0xFB, length >= 3 else { return }
            let mask = UInt16(report[1]) | (UInt16(report[2]) << 8)
            Unmanaged<RemoteButtons>.fromOpaque(context!).takeUnretainedValue().update(RemoteButton(rawValue: mask))
        }, context)
        setConnected(true)
    }

    private func detach(_ device: IOHIDDevice) {
        reportBuffers.removeValue(forKey: device)?.deallocate()
        if reportBuffers.isEmpty {
            update([])
            setConnected(false)
        }
    }

    private func update(_ new: RemoteButton) {
        guard new != buttons else { return }
        buttons = new
        onButtonsChanged?(new)
    }

    private func setConnected(_ connected: Bool) {
        guard connected != isConnected else { return }
        isConnected = connected
        AppLog.write("remote \(connected ? "connected" : "disconnected")")
        onConnectionChanged?(connected)
    }
}
