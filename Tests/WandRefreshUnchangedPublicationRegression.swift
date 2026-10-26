import Combine
import Foundation

/// Compiles with AppState.swift and RemoteButton.swift. Not a SwiftPM target: Package.swift is shared.
@main
enum WandRefreshUnchangedPublicationRegression {
    static func main() {
        let state = AppState()
        var publishes = 0
        let subscription = state.objectWillChange.sink { publishes += 1 }
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() {
                fputs("FAIL \(message) publishes=\(publishes)\n", stderr)
                exit(1)
            }
        }

        state.remoteConnected = false
        state.accessibilityTrusted = false
        state.helperRunning = false
        state.helperApproved = false
        state.driverInstalled = false
        state.helperDetail = ""
        state.pressed = []
        state.dictating = false
        check(publishes == 0, "unchanged refresh fields")

        state.remoteConnected = true
        check(publishes == 1, "remoteConnected change")
        state.helperDetail = "Running."
        check(publishes == 2, "helperDetail change")
        state.pressed = [.siri]
        check(publishes == 3, "pressed change")
        state.helperRunning = true
        state.helperApproved = true
        state.driverInstalled = true
        state.accessibilityTrusted = true
        state.dictating = true
        check(publishes == 8, "remaining changes")

        state.remoteConnected = true
        state.helperDetail = "Running."
        state.pressed = [.siri]
        state.helperRunning = true
        state.helperApproved = true
        state.driverInstalled = true
        state.accessibilityTrusted = true
        state.dictating = true
        check(publishes == 8, "repeat assignment")

        state.remoteConnected = false
        state.helperDetail = "Allowed, starting…"
        check(publishes == 10, "later real changes")
        _ = subscription
    }
}
