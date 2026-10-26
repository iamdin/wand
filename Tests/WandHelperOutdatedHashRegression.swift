import Foundation

/// Compiles with Sources/WandApp/Helper/HelperStatus.swift. Not a SwiftPM target: Package.swift is shared.
@main
enum WandHelperOutdatedHashRegression {
    static func main() {
        var failed = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() {
                failed += 1
                fputs("FAIL \(message)\n", stderr)
            }
        }

        let same = "aaaaaaaaaaaaaaaa"
        let other = "bbbbbbbbbbbbbbbb"
        check(!HelperStatus.isOutdated(alive: true, executableHash: nil, bundledHelperHash: other), "nil running hash")
        check(!HelperStatus.isOutdated(alive: true, executableHash: "", bundledHelperHash: other), "empty running hash")
        check(!HelperStatus.isOutdated(alive: true, executableHash: other, bundledHelperHash: ""), "empty bundled hash")
        check(!HelperStatus.isOutdated(alive: true, executableHash: nil, bundledHelperHash: ""), "both missing")
        check(!HelperStatus.isOutdated(alive: false, executableHash: other, bundledHelperHash: same), "not running is not an upgrade")
        check(!HelperStatus.isOutdated(alive: true, executableHash: same, bundledHelperHash: same), "same hash")
        check(HelperStatus.isOutdated(alive: true, executableHash: other, bundledHelperHash: same), "two nonempty differing hashes")

        let bundled = HelperStatus.bundledHelperHash
        let live = HelperStatus(pid: ProcessInfo.processInfo.processIdentifier, executableHash: bundled.isEmpty ? other : bundled + "ff")
        let sameLive = HelperStatus(pid: live.pid, executableHash: bundled)
        let dead = HelperStatus(pid: nil, executableHash: other)
        check(live.helperAlive, "current process counts as live")
        check(!dead.helperAlive && !dead.isOutdated, "missing pid is not outdated")
        if bundled.isEmpty {
            check(!live.isOutdated, "unreadable bundle hash must not register an upgrade")
        } else {
            check(live.isOutdated, "live helper with a different hash")
            check(!sameLive.isOutdated, "live helper already on the bundled hash")
        }

        if failed != 0 { exit(1) }
    }
}
