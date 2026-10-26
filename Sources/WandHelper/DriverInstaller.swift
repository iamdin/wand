import Foundation

/// Keeps /Library/Audio/Plug-Ins/HAL/Wand.driver equal to the copy shipped inside the app
/// bundle (Contents/Resources/Wand.driver, next to this helper's Contents/MacOS). Runs as root.
/// Installing restarts coreaudiod, which briefly interrupts all audio, so it only happens on change.
enum DriverInstaller {
    static let installedPath = "/Library/Audio/Plug-Ins/HAL/Wand.driver"
    static let deviceUID = "Wand:Input"

    enum Outcome { case upToDate, installed, bundleMissing, failed(String) }

    /// Resolved from the real executable path (launchd does not pass a usable argv[0]).
    static var bundledPath: String {
        let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        return executable.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Wand.driver").path
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: installedPath + "/Contents/MacOS/Wand") }

    static func sync() -> Outcome {
        let fm = FileManager.default
        let source = bundledPath
        guard fm.fileExists(atPath: source + "/Contents/MacOS/Wand") else { return .bundleMissing }
        if isInstalled && sameContents(source, installedPath) { return .upToDate }
        do {
            try fm.createDirectory(atPath: (installedPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            let staging = installedPath + ".new"
            try? fm.removeItem(atPath: staging)
            try fm.copyItem(atPath: source, toPath: staging)
            try? fm.removeItem(atPath: installedPath)
            try fm.moveItem(atPath: staging, toPath: installedPath)
        } catch {
            return .failed("\(error)")
        }
        restartCoreAudio()
        return .installed
    }

    /// The binary and Info.plist are the only files that matter for behaviour.
    private static func sameContents(_ a: String, _ b: String) -> Bool {
        let fm = FileManager.default
        return ["Contents/MacOS/Wand", "Contents/Info.plist"].allSatisfy {
            fm.contentsEqual(atPath: a + "/" + $0, andPath: b + "/" + $0)
        }
    }

    /// coreaudiod is SIP-protected: `launchctl kickstart` is refused even for root, but a SIGTERM is
    /// delivered and launchd respawns it, which reloads the plug-in directory.
    static func restartCoreAudio() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["-TERM", "coreaudiod"]
        try? process.run()
        process.waitUntilExit()
    }
}
