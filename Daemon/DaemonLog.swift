import Foundation

/// Appends timestamped lines to /Library/Logs/RemoteMic/daemon.log (readable by the user).
final class DaemonLog {
    private let url = URL(fileURLWithPath: RemoteMic.logDirectory + "/daemon.log")
    private let formatter = ISO8601DateFormatter()

    init() {
        try? FileManager.default.createDirectory(atPath: RemoteMic.logDirectory, withIntermediateDirectories: true)
    }

    func write(_ message: String) {
        let line = formatter.string(from: Date()) + " " + message + "\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
