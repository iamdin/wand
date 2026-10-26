import Foundation

/// What the setup card should emphasize. Pure so first-run rules can be checked without
/// opening Settings, registering the helper, or creating a Bluetooth central.
enum OnboardingPlan {
    struct Input: Equatable {
        var helperApproved: Bool
        var microphoneReady: Bool
        var accessibilityTrusted: Bool
        var remoteConnected: Bool
        var pairing: PairingGate
    }

    enum PairingGate: Equatable {
        case clear, busy, bluetoothOff, bluetoothDenied, failed
    }

    /// The single next thing Wand can ask for. The dictation app stays manual and is never an action.
    enum Action: Equatable {
        case approveHelper
        case allowAccessibility
        case startPairing
        case waitForPairing
        case turnBluetoothOn
        case allowBluetooth
        case retryPairing
        case retryMicrophone
        case done
    }

    static let externalAppCompletesSetup = false

    static let accessibilitySettingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let microphoneSettingsURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
    static let bluetoothPrivacyURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"
    static let bluetoothRadioURL = "x-apple.systempreferences:com.apple.BluetoothSettings"

    static let dictationHintNone = "In your dictation app, choose “Wand” as the microphone. Holding Siri only opens the microphone; no shortcut is sent. This step is manual."
    static let dictationHintFormat = "In your dictation app, choose “Wand” as the microphone and set the push-to-talk shortcut to %@ (same as the Siri key). This step is manual."

    static let localizedKeys = [
        dictationHintNone,
        dictationHintFormat,
        "Allowed. The Wand microphone is not ready yet.",
        "Almost ready",
        "The background service is allowed. The microphone is still starting.",
        "Try Again",
        "Next",
        "Open Bluetooth Settings",
        "Open Microphone Settings",
    ]

    static func next(_ input: Input) -> Action {
        if !input.helperApproved { return .approveHelper }
        if !input.accessibilityTrusted { return .allowAccessibility }
        if !input.remoteConnected {
            switch input.pairing {
            case .bluetoothOff: return .turnBluetoothOn
            case .bluetoothDenied: return .allowBluetooth
            case .failed: return .retryPairing
            case .busy: return .waitForPairing
            case .clear: return .startPairing
            }
        }
        if !input.microphoneReady { return .retryMicrophone }
        return .done
    }

    /// Login Items approval, not “the microphone works”.
    static func helperStepDone(_ input: Input) -> Bool { input.helperApproved }

    /// Returning users keep the collapsed card while a helper restarts. Copy, not the checkmark, says the mic isn't ready.
    static func userStepsDone(_ input: Input) -> Bool {
        input.helperApproved && input.accessibilityTrusted && input.remoteConnected
    }

    static func showAllSet(_ input: Input) -> Bool {
        userStepsDone(input) && input.microphoneReady && input.pairing != .busy
    }

    /// Automatic steps may collapse. A busy pairing attempt stays open so Cancel remains reachable.
    static func collapsesAutomaticSteps(_ input: Input) -> Bool {
        userStepsDone(input) && input.pairing != .busy
    }

    /// The dictation-app hint is manual and stays on screen after the automatic steps collapse.
    static func showsManualGuidanceWhenCollapsed(_ input: Input) -> Bool {
        collapsesAutomaticSteps(input)
    }

    static func pairingCancelVisible(_ input: Input) -> Bool { input.pairing == .busy }

    /// Only the live Login Items status. A re-register must not paint a checkmark that was never granted.
    static func showsApproval(approvedNow: Bool) -> Bool { approvedNow }

    /// Only resume a pairing attempt that Settings can unblock. A failure waits for Try Again.
    static func shouldResumePairing(_ gate: PairingGate, remoteConnected: Bool) -> Bool {
        !remoteConnected && (gate == .bluetoothOff || gate == .bluetoothDenied)
    }

    static func dictationHint(isNone: Bool, shortTitle: String) -> String {
        if isNone || shortTitle.isEmpty { return dictationHintNone }
        return String(format: dictationHintFormat, shortTitle)
    }
}

/// Sound Check stays off until the user turns Record on, including after they return from Settings.
enum SoundCheckRecovery {
    enum Gate: Equatable { case permission, device, other }
    enum AfterReturn: Equatable { case unchanged, readyToAsk }

    static func afterReturn(gate: Gate, permissionGranted: Bool, deviceAvailable: Bool) -> AfterReturn {
        switch gate {
        case .permission where permissionGranted: return .readyToAsk
        case .device where deviceAvailable: return .readyToAsk
        case .permission, .device, .other: return .unchanged
        }
    }
}
