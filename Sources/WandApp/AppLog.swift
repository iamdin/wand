import Foundation

enum AppLog {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Wand/app.log")
    private static let formatter = ISO8601DateFormatter()
    private static let queue = DispatchQueue(label: "dev.vibest.wand.app.log")

    static func write(_ message: String) {
        let line = formatter.string(from: Date()) + " " + message + "\n"
        queue.async {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
