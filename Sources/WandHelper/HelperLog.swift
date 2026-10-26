import Foundation

/// Append-only text log at /Library/Logs/Wand/helper.log. Never receives raw HCI bytes.
enum HelperLog {
    static let url = URL(fileURLWithPath: "/Library/Logs/Wand/helper.log")
    private static let formatter = ISO8601DateFormatter()

    /// The daemon runs with a restrictive umask, so the directory and file are made world-readable
    /// explicitly; the menu-bar app and the user need to read them.
    private static var prepared = false

    static func write(_ message: String) {
        if !prepared { prepare(); prepared = true }
        let line = formatter.string(from: Date()) + " " + message + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        }
    }

    /// Also repairs permissions left by earlier builds that logged with the daemon's umask.
    private static func prepare() {
        let fm = FileManager.default
        let directory = url.deletingLastPathComponent().path
        try? fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    }
}
