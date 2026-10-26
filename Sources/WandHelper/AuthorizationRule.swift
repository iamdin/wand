import Foundation
import Security

/// The packet-logger service checks the right `com.apple.PacketLogger.HCI`. On a Mac that never ran
/// PacketLogger the right may be undefined, in which case the system falls back to its default rule
/// and a root client without a UI session cannot satisfy it. Running as root, define it once with
/// the same shape Apple's tool creates: admin users authenticate, root is allowed without a prompt.
enum AuthorizationRule {
    static let rightName = "com.apple.PacketLogger.HCI"

    /// Returns true when the right is defined afterwards (already present, or created now).
    static func ensureDefined() -> Bool {
        var existing: CFDictionary?
        if AuthorizationRightGet(rightName, &existing) == errAuthorizationSuccess { return true }
        var ref: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &ref) == errAuthorizationSuccess, let ref else { return false }
        defer { AuthorizationFree(ref, []) }
        let rule: [String: Any] = [
            "class": "user",
            "group": "admin",
            "authenticate-user": true,
            "allow-root": true,
            "shared": true,
        ]
        let status = AuthorizationRightSet(ref, rightName, rule as CFDictionary,
                                           "Bluetooth data capture" as CFString, nil, nil)
        return status == errAuthorizationSuccess
    }
}
