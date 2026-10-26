import Foundation
import Security

/// Temp-bundle checks for driver install identity. Never touches /Library or coreaudiod.
@main
enum DriverSignatureIdentityRegression {
    static var restarts = 0
    static var failed = 0

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            failed += 1
            fputs("FAIL \(message)\n", stderr)
        }
    }

    static func run(_ launch: String, _ args: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            fputs("FAIL launch \(launch): \(error)\n", stderr)
            return 1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    static func writeBundle(at bundle: URL, marker: Int, version: String) throws {
        let macOS = bundle.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let source = bundle.deletingLastPathComponent().appendingPathComponent("marker-\(marker).c")
        try "int wand_marker = \(marker);\nvoid Wand_Create(void) {}\n".write(to: source, atomically: true, encoding: .utf8)
        let exe = macOS.appendingPathComponent("Wand")
        if run("/usr/bin/clang", ["-bundle", "-o", exe.path, source.path]) != 0 {
            throw NSError(domain: "clang", code: 1)
        }
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleExecutable</key><string>Wand</string>
        <key>CFBundleIdentifier</key><string>dev.vibest.wand.driver</string>
        <key>CFBundlePackageType</key><string>BNDL</string>
        <key>CFBundleVersion</key><string>\(version)</string>
        </dict></plist>
        """
        try plist.write(to: bundle.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
    }

    static func signingIdentity() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-identity", "-v", "-p", "codesigning"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try? process.run()
        process.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.contains("\"Wand Development\"") ? "Wand Development" : "-"
    }

    static func sign(_ bundle: URL, identity: String) -> Int32 {
        run("/usr/bin/codesign", ["--force", "--sign", identity, "--identifier", "dev.vibest.wand.driver", bundle.path])
    }

    static func machO(_ bundle: URL) -> Data? {
        try? Data(contentsOf: bundle.appendingPathComponent("Contents/MacOS/Wand"))
    }

    static func main() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wand-driver-identity-\(getpid())")
        let source = root.appendingPathComponent("src.driver")
        let installed = root.appendingPathComponent("hal/Wand.driver")
        defer { try? FileManager.default.removeItem(at: root) }

        DriverInstaller.installedPath = installed.path
        DriverInstaller.onRestart = { restarts += 1 }
        check(!DriverInstaller.installedPath.hasPrefix("/Library"), "test redirected the install path")

        let identity = signingIdentity()
        check(identity != "-", "CMS re-sign needs the Wand Development identity; ad-hoc signatures have no timestamp")
        if identity == "-" { exit(1) }

        do {
            try writeBundle(at: source, marker: 1, version: "1")
        } catch {
            fputs("FAIL fixture: \(error)\n", stderr)
            exit(1)
        }
        check(sign(source, identity: identity) == 0, "initial sign")

        restarts = 0
        switch DriverInstaller.sync(from: source.path) {
        case .installed: break
        default: check(false, "first install of a valid driver")
        }
        check(restarts == 1, "first install restarts once, got \(restarts)")

        restarts = 0
        switch DriverInstaller.sync(from: source.path) {
        case .upToDate: break
        default: check(false, "unchanged driver stays current")
        }
        check(restarts == 0, "unchanged driver does not restart")

        Thread.sleep(forTimeInterval: 1.1) // CMS signing time is whole seconds; same-second re-sign can be byte-identical.
        check(sign(source, identity: identity) == 0, "re-sign same code")
        let sourceBytes = machO(source)
        let installedBytes = machO(installed)
        check(sourceBytes != nil && sourceBytes != installedBytes, "re-sign changed signature bytes")
        check(DriverInstaller.sameValidatedDriver(source.path, installed.path), "same code re-signed is the same driver")
        restarts = 0
        switch DriverInstaller.sync(from: source.path) {
        case .upToDate: break
        default: check(false, "signature-only churn must not reinstall")
        }
        check(restarts == 0, "no restart on unknown presence or signature churn, got \(restarts)")

        do { try writeBundle(at: source, marker: 1, version: "2") } catch { check(false, "plist rewrite") }
        check(sign(source, identity: identity) == 0, "re-sign metadata")
        check(!DriverInstaller.sameValidatedDriver(source.path, installed.path), "Info.plist change is a different driver")
        restarts = 0
        switch DriverInstaller.sync(from: source.path) {
        case .installed: break
        default: check(false, "metadata change installs")
        }
        check(restarts == 1, "metadata change restarts once, got \(restarts)")

        do { try writeBundle(at: source, marker: 2, version: "2") } catch { check(false, "code rewrite") }
        check(sign(source, identity: identity) == 0, "re-sign code")
        check(!DriverInstaller.sameValidatedDriver(source.path, installed.path), "code change is a different driver")
        restarts = 0
        switch DriverInstaller.sync(from: source.path) {
        case .installed: break
        default: check(false, "code change installs")
        }
        check(restarts == 1, "code change restarts once, got \(restarts)")

        let signedInstalled = machO(installed)
        check(run("/usr/bin/codesign", ["--remove-signature", installed.path]) == 0, "strip installed signature")
        let strippedInstalled = machO(installed)
        check(strippedInstalled != nil && strippedInstalled != signedInstalled, "stripping the installed signature changed its bytes")
        check(DriverInstaller.validatedIdentity(at: installed.path) == nil, "installed identity is unavailable")
        restarts = 0
        for attempt in 1...2 {
            switch DriverInstaller.sync(from: source.path) {
            case .failed(let reason):
                check(reason.contains("installed"), "attempt \(attempt) names the installed signature, got \(reason)")
            default:
                check(false, "attempt \(attempt) must not install over an invalid installed driver")
            }
        }
        check(restarts == 0, "invalid installed identity caused \(restarts) restarts")
        check(machO(installed) == strippedInstalled, "repeated sync replaced the invalid installed driver")

        let kept = machO(installed)
        check(run("/usr/bin/codesign", ["--remove-signature", source.path]) == 0, "strip signature")
        check(DriverInstaller.validatedIdentity(at: source.path) == nil, "unsigned bundle has no identity")
        check(DriverInstaller.validatedIdentity(at: root.appendingPathComponent("missing.driver").path) == nil, "missing bundle has no identity")
        check(!DriverInstaller.sameValidatedDriver(source.path, installed.path), "invalid identity is not the installed driver")
        check(!DriverInstaller.sameValidatedDriver(source.path, source.path), "two invalid identities are not a match")
        restarts = 0
        switch DriverInstaller.sync(from: source.path) {
        case .failed(let reason): check(reason.contains("signature"), "failure names the signature, got \(reason)")
        default: check(false, "invalid bundled driver must not install")
        }
        check(restarts == 0, "invalid identity does not restart")
        check(machO(installed) == kept, "invalid bundle left the installed driver in place")

        restarts = 0
        switch DriverInstaller.sync(from: root.appendingPathComponent("missing.driver").path) {
        case .bundleMissing: break
        default: check(false, "missing bundle")
        }
        check(restarts == 0, "missing bundle does not restart")

        if failed != 0 { exit(1) }
        print("driver signature identity regression ok")
    }
}
