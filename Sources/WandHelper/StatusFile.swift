import CryptoKit
import Foundation

/// World-readable snapshot of the helper's state for the menu-bar app, rewritten atomically.
struct StatusFile {
    static let path = "/Library/Application Support/Wand/status.json"

    var hciConnected = false
    var driverInstalled = false
    var voiceFramesTotal = 0
    var lastVoiceAt: Date?
    var lastError: String?
    /// SHA-256 of the running helper binary, so the app can tell when the bundle holds a newer one.
    let executableHash = StatusFile.hashOfRunningExecutable()

    static func hashOfRunningExecutable() -> String {
        guard let url = Bundle.main.executableURL, let data = try? Data(contentsOf: url) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func write() {
        let iso = ISO8601DateFormatter()
        var json: [String: Any] = [
            "pid": Int(getpid()),
            "hciConnected": hciConnected,
            "driverInstalled": driverInstalled,
            "voiceFramesTotal": voiceFramesTotal,
            "updatedAt": iso.string(from: Date()),
            "executableHash": executableHash,
        ]
        json["lastVoiceAt"] = lastVoiceAt.map(iso.string(from:)) ?? NSNull()
        json["lastError"] = lastError ?? NSNull()
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { return }
        let directory = (Self.path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o755])
        let temporary = Self.path + ".tmp"
        guard FileManager.default.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o644]) else { return }
        rename(temporary, Self.path)
    }
}
