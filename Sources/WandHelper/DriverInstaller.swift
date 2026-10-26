import Foundation
import Security

/// Keeps /Library/Audio/Plug-Ins/HAL/Wand.driver equal to the copy shipped inside the app
/// bundle (Contents/Resources/Wand.driver, next to this helper's Contents/MacOS). Runs as root.
/// Installing restarts coreaudiod, which briefly interrupts all audio, so it only happens when the
/// validated code identity or Info.plist actually changes. A CMS signing-time change is not a change.
enum DriverInstaller {
    /// Tests point this at a temp bundle. Production uses the HAL plug-in directory.
    static var installedPath = "/Library/Audio/Plug-Ins/HAL/Wand.driver"
    /// Tests replace this so a fixture install never signals the live audio server.
    static var onRestart: () -> Void = restartCoreAudio

    enum Outcome { case upToDate, installed, bundleMissing, failed(String) }

    struct CodeIdentity: Equatable {
        /// kSecCodeInfoUnique. Stable for an existing signature; not the CMS blob.
        let unique: Data
        /// kSecCodeInfoPList, the Info.plist sealed into the signature.
        let sealedInfoPlist: Data
        /// On-disk Info.plist. Behaviour metadata even if a future signature omitted it.
        let infoPlist: Data
    }

    /// Resolved from the real executable path (launchd does not pass a usable argv[0]).
    static var bundledPath: String {
        let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        return executable.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Wand.driver").path
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: installedPath + "/Contents/MacOS/Wand") }

    /// `from` overrides the bundled driver for tests. Presence is not an input: a missing or hung
    /// HAL must not stall startup or cause a second restart.
    static func sync(from bundled: String? = nil) -> Outcome {
        let fm = FileManager.default
        let source = bundled ?? bundledPath
        guard fm.fileExists(atPath: source + "/Contents/MacOS/Wand") else { return .bundleMissing }
        guard let sourceIdentity = validatedIdentity(at: source) else {
            return .failed("bundled driver signature is not valid")
        }
        if isInstalled {
            // The executable is already there. A signature we cannot validate is not a first install
            // and not an upgrade: replacing it would restart coreaudiod on every sync.
            guard let installedIdentity = validatedIdentity(at: installedPath) else {
                return .failed("installed driver signature is not valid")
            }
            if sourceIdentity == installedIdentity { return .upToDate }
        }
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
        onRestart()
        return .installed
    }

    /// Nil when the bundle is missing, unsigned, or fails SecStaticCodeCheckValidity.
    /// Two nils are not a match: an unvalidated identity is never "the same driver".
    static func validatedIdentity(at bundlePath: String) -> CodeIdentity? {
        var code: SecStaticCode?
        let url = URL(fileURLWithPath: bundlePath, isDirectory: true) as CFURL
        guard SecStaticCodeCreateWithPath(url, [], &code) == errSecSuccess, let code else { return nil }
        // [] is kSecCSDefaultFlags. Passing it does not itself turn on online revocation or notarization checks.
        guard SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        // Header: only trust signing information after CheckValidity succeeds.
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let information = information as? [String: Any],
              let unique = information[kSecCodeInfoUnique as String] as? Data,
              let sealed = information[kSecCodeInfoPList as String],
              let sealedInfoPlist = try? PropertyListSerialization.data(fromPropertyList: sealed, format: .binary, options: 0)
        else { return nil }
        let plistURL = URL(fileURLWithPath: bundlePath).appendingPathComponent("Contents/Info.plist")
        guard let infoPlist = try? Data(contentsOf: plistURL), !infoPlist.isEmpty else { return nil }
        return CodeIdentity(unique: unique, sealedInfoPlist: sealedInfoPlist, infoPlist: infoPlist)
    }

    static func sameValidatedDriver(_ bundled: String, _ installed: String) -> Bool {
        guard let left = validatedIdentity(at: bundled), let right = validatedIdentity(at: installed) else { return false }
        return left == right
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
