import CryptoKit
import Foundation

/// Snapshot the helper refreshes every second at /Library/Application Support/Wand/status.json.
/// Every field is optional so an older or newer helper never breaks the menu.
struct HelperStatus: Decodable {
    static let path = "/Library/Application Support/Wand/status.json"

    var pid: Int32?
    var hciConnected: Bool?
    var driverInstalled: Bool?
    var voiceFramesTotal: Int?
    var lastVoiceAt: String?   // ISO8601 or null
    var lastError: String?
    var updatedAt: String?
    var executableHash: String?

    /// nil when the file is missing or unreadable (helper not running yet).
    static func load() -> HelperStatus? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(HelperStatus.self, from: data)
    }

    /// SHA-256 of the helper inside this app bundle; differs from `executableHash` after an upgrade.
    static let bundledHelperHash: String = {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/wand-helper")
        guard let data = try? Data(contentsOf: url) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }()

    /// True when a helper is running but it is not the one shipped in this bundle.
    var isOutdated: Bool { helperAlive && executableHash != Self.bundledHelperHash }

    /// The helper's own process is alive, not just its last status file.
    var helperAlive: Bool {
        guard let pid, pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}
