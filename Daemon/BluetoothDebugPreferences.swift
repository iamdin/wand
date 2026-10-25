import Foundation

/// bluetoothd refuses live HCI to the packet-logger service ("Bluetooth Profile Required") unless the
/// HCITraces dictionary exists in /Library/Preferences/com.apple.MobileBluetooth.debug. Only
/// HCILiveTraces is needed (verified on macOS 26.3); HCISkipAuth is deliberately not set.
enum BluetoothDebugPreferences {
    private static let domain = "com.apple.MobileBluetooth.debug" as CFString
    private static let key = "HCITraces" as CFString

    static var isEnabled: Bool {
        let value = CFPreferencesCopyValue(key, domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        return (value as? [String: Any])?["HCILiveTraces"] as? Bool == true
    }

    /// Writes the key if missing and asks bluetoothd to reload its debug configuration.
    /// Returns true when the key is present afterwards. Requires root.
    @discardableResult
    static func ensureEnabled() -> Bool {
        if isEnabled { return true }
        CFPreferencesSetValue(key, ["HCILiveTraces": true] as CFDictionary, domain,
                              kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        reloadBluetoothd()
        return isEnabled
    }

    /// Removes the key (used on uninstall) and reloads bluetoothd.
    static func remove() {
        CFPreferencesSetValue(key, nil, domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(domain, kCFPreferencesAnyUser, kCFPreferencesAnyHost)
        reloadBluetoothd()
    }

    /// SIGUSR1 makes bluetoothd re-read its debug preferences without dropping connections.
    private static func reloadBluetoothd() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["-USR1", "bluetoothd"]
        try? process.run()
        process.waitUntilExit()
    }
}
