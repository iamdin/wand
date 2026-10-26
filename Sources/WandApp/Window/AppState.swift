import Foundation

/// Everything the main window shows, published by `AppDelegate` from the button monitor,
/// the helper's status file and the permission checks.
final class AppState: ObservableObject {
    @Published var pressed: RemoteButton = []
    @Published var remoteConnected = false
    @Published var helperRunning = false
    /// The user approved the background service once (Login Items); stays true across helper restarts.
    @Published var helperApproved = false
    @Published var helperDetail = ""
    @Published var driverInstalled = false
    @Published var accessibilityTrusted = false
    @Published var dictating = false

    var microphoneReady: Bool { helperRunning && driverInstalled }
    /// Everything the user has to do is done. A helper that is merely restarting does not count against it.
    var allReady: Bool { (helperApproved || microphoneReady) && accessibilityTrusted && remoteConnected }
}
