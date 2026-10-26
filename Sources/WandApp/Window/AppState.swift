import Foundation

/// Everything the main window shows, published by `AppDelegate` from the button monitor,
/// the helper's status file and the permission checks.
final class AppState: ObservableObject {
    @Published var pressed: RemoteButton = []
    @Published var remoteConnected = false
    @Published var helperRunning = false
    @Published var helperDetail = ""
    @Published var driverInstalled = false
    @Published var accessibilityTrusted = false
    @Published var dictating = false

    var microphoneReady: Bool { helperRunning && driverInstalled }
    var allReady: Bool { microphoneReady && accessibilityTrusted && remoteConnected }
}
