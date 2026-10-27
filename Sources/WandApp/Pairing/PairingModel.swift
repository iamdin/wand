import Foundation

/// SwiftUI-facing wrapper around `RemotePairing`.
final class PairingModel: ObservableObject {
    @Published private(set) var state: RemotePairing.State = .idle
    private let pairing = RemotePairing()

    init() {
        pairing.onStateChange = { [weak self] in self?.state = $0 }
    }

    var isBusy: Bool {
        switch state {
        case .scanning, .connecting, .reading: return true
        default: return false
        }
    }

    func start() { pairing.start() }
    func cancel() { pairing.cancel() }

    var pairingGate: OnboardingPlan.PairingGate {
        switch state {
        case .bluetoothOff: return .bluetoothOff
        case .unauthorized: return .bluetoothDenied
        case .failed: return .failed
        case .scanning, .connecting, .reading: return .busy
        default: return .clear
        }
    }

    /// After Settings, re-check a blocked radio or permission. Does not start a new pairing.
    func resumeIfBlocked(remoteConnected: Bool) {
        guard OnboardingPlan.shouldResumePairing(pairingGate, remoteConnected: remoteConnected) else { return }
        start()
    }

    func message(remoteConnected: Bool) -> String {
        switch state {
        case .idle:
            return remoteConnected
                ? L("Remote connected.")
                : L("1. Put the remote next to your Mac.\n2. Hold Back and Volume + together for about 5 seconds, until the light blinks.\n3. Click “Start Pairing”. No need to open System Settings.")
        case .bluetoothOff: return L("Bluetooth is off on this Mac. Turn it on first.")
        case .unauthorized: return L("No Bluetooth permission: allow Wand in System Settings › Privacy & Security › Bluetooth.")
        case .scanning: return L("Looking for a remote in pairing mode… (up to 3 minutes)")
        case .connecting: return L("Found the remote, connecting…")
        case .reading: return L("Pairing…")
        case .bonded:
            return remoteConnected ? L("Paired. The remote is connected.") : L("Paired, waiting for macOS to see the buttons… press any key on the remote.")
        case .failed(let message): return message
        }
    }
}
