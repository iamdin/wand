import Foundation

/// bluetoothd refuses the packet-logger service ("Bluetooth Profile Required") unless the HCITraces
/// dictionary exists in /Library/Preferences/com.apple.MobileBluetooth.debug. HCILiveTraces alone is
/// enough (verified on macOS 26.3, survives reboot); HCISkipAuth is deliberately never set.
enum BluetoothDebugPreferences {
    private static let domain = "com.apple.MobileBluetooth.debug" as CFString
    private static let key = "HCITraces" as CFString

    static var isLiveTracingEnabled: Bool {
        let value = CFPreferencesCopyValue(key, domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        return (value as? [String: Any])?["HCILiveTraces"] as? Bool == true
    }

    /// Writes the key when missing and asks bluetoothd to reload (SIGUSR1 keeps connections alive).
    /// Requires root. Returns the state afterwards.
    @discardableResult
    static func ensureLiveTracing() -> Bool {
        if isLiveTracingEnabled { return true }
        CFPreferencesSetValue(key, ["HCILiveTraces": true] as CFDictionary, domain,
                              kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        let reload = Process()
        reload.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        reload.arguments = ["-USR1", "bluetoothd"]
        try? reload.run()
        reload.waitUntilExit()
        return isLiveTracingEnabled
    }
}
