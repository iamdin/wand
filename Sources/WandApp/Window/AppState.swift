import Combine
import Foundation

/// Everything the main window shows, published by `AppDelegate` from the button monitor,
/// the helper's status file and the permission checks.
final class AppState: ObservableObject {
    /// Manual publisher: `@Published` emits on every assignment, including the unchanged 1 Hz refresh.
    let objectWillChange = ObservableObjectPublisher()

    var pressed: RemoteButton = [] { willSet { publish(pressed, newValue) } }
    var remoteConnected = false { willSet { publish(remoteConnected, newValue) } }
    var helperRunning = false { willSet { publish(helperRunning, newValue) } }
    /// The user approved the background service once (Login Items); stays true across helper restarts.
    var helperApproved = false { willSet { publish(helperApproved, newValue) } }
    var helperDetail = "" { willSet { publish(helperDetail, newValue) } }
    var driverInstalled = false { willSet { publish(driverInstalled, newValue) } }
    var accessibilityTrusted = false { willSet { publish(accessibilityTrusted, newValue) } }
    var dictating = false { willSet { publish(dictating, newValue) } }

    var microphoneReady: Bool { helperRunning && driverInstalled }
    /// Everything the user has to do is done. A helper that is merely restarting does not count against it.
    var allReady: Bool { (helperApproved || microphoneReady) && accessibilityTrusted && remoteConnected }

    private func publish<T: Equatable>(_ old: T, _ new: T) {
        if old != new { objectWillChange.send() }
    }
}
