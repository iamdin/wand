import Foundation

/// First-run rules: next action, approval vs microphone, recovery, and the Siri hint.
///   Tests/run-onboarding-regression.sh
@main
enum OnboardingRegression {
    static func main() {
        let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }

        let fresh = OnboardingPlan.Input(helperApproved: false, microphoneReady: false,
                                         accessibilityTrusted: false, remoteConnected: false, pairing: .clear)
        check(OnboardingPlan.next(fresh) == .approveHelper, "fresh start asks for the helper first")
        check(!OnboardingPlan.helperStepDone(fresh), "helper step starts incomplete")

        var approved = fresh
        approved.helperApproved = true
        check(OnboardingPlan.helperStepDone(approved), "approval stays done without a microphone")
        check(!approved.microphoneReady, "approval is not the microphone")
        check(OnboardingPlan.next(approved) == .allowAccessibility, "next ask is Accessibility, not another helper prompt")

        var paired = approved
        paired.accessibilityTrusted = true
        paired.remoteConnected = false
        paired.pairing = .bluetoothOff
        check(OnboardingPlan.next(paired) == .turnBluetoothOn, "bluetooth off is the recovery")
        check(OnboardingPlan.shouldResumePairing(.bluetoothOff, remoteConnected: false), "resume bluetooth-off without relaunch")
        paired.pairing = .bluetoothDenied
        check(OnboardingPlan.next(paired) == .allowBluetooth, "bluetooth denied is the recovery")
        check(OnboardingPlan.shouldResumePairing(.bluetoothDenied, remoteConnected: false), "resume bluetooth denial without relaunch")
        check(!OnboardingPlan.shouldResumePairing(.failed, remoteConnected: false), "a failed scan waits for Try Again")
        check(!OnboardingPlan.shouldResumePairing(.bluetoothOff, remoteConnected: true), "a connected remote is not re-paired")
        paired.pairing = .failed
        check(OnboardingPlan.next(paired) == .retryPairing, "pairing failure retries pairing only")
        check(OnboardingPlan.helperStepDone(paired) && paired.accessibilityTrusted, "retry keeps earlier steps")

        paired.remoteConnected = true
        paired.pairing = .clear
        paired.microphoneReady = false
        check(OnboardingPlan.userStepsDone(paired), "returning user stays collapsed while the mic starts")
        check(OnboardingPlan.showsManualGuidanceWhenCollapsed(paired), "manual hint stays visible while the mic starts")
        check(!OnboardingPlan.showAllSet(paired), "All set requires the microphone")
        check(OnboardingPlan.next(paired) == .retryMicrophone, "mic not ready is its own retry")
        paired.microphoneReady = true
        check(OnboardingPlan.showAllSet(paired) && OnboardingPlan.next(paired) == .done, "ready only when the mic is ready")
        check(OnboardingPlan.showsManualGuidanceWhenCollapsed(paired), "manual hint stays after automatic setup")
        check(!OnboardingPlan.externalAppCompletesSetup, "dictation app setup stays manual")

        var connectedBusy = paired
        connectedBusy.pairing = .busy
        check(OnboardingPlan.next(connectedBusy) != .waitForPairing, "a connected remote is not treated as still pairing")
        check(OnboardingPlan.pairingCancelVisible(connectedBusy), "busy pairing stays cancellable after the remote connects")
        check(!OnboardingPlan.collapsesAutomaticSteps(connectedBusy), "busy pairing keeps Cancel on screen")
        check(!OnboardingPlan.showAllSet(connectedBusy), "All set waits until pairing is no longer busy")

        check(OnboardingPlan.showsApproval(approvedNow: true), "live approval shows")
        check(!OnboardingPlan.showsApproval(approvedNow: false), "missing approval is not invented")

        let none = OnboardingPlan.dictationHint(isNone: true, shortTitle: "fn")
        check(none == OnboardingPlan.dictationHintNone, "disabled Siri ignores the fn fallback")
        check(!none.contains("fn"), "disabled Siri hint must not say fn")
        check(OnboardingPlan.dictationHint(isNone: false, shortTitle: "").contains("no shortcut"), "empty shortcut is the none hint")
        let custom = OnboardingPlan.dictationHint(isNone: false, shortTitle: "Right ⌥")
        check(custom.contains("Right ⌥") && !custom.contains("fn"), "hint follows the selected shortcut")

        check(SoundCheckRecovery.afterReturn(gate: .permission, permissionGranted: true, deviceAvailable: false) == .readyToAsk,
              "mic permission return does not start recording")
        check(SoundCheckRecovery.afterReturn(gate: .permission, permissionGranted: false, deviceAvailable: true) == .unchanged,
              "still denied stays blocked")
        check(SoundCheckRecovery.afterReturn(gate: .device, permissionGranted: true, deviceAvailable: true) == .readyToAsk,
              "device return is ready to ask, not recording")
        check(SoundCheckRecovery.afterReturn(gate: .other, permissionGranted: true, deviceAvailable: true) == .unchanged,
              "an open sound check is not restarted from Settings")

        let strings = (root as NSString).appendingPathComponent("Packaging/Localization/zh-Hans.lproj/Localizable.strings")
        let text = (try? String(contentsOfFile: strings, encoding: .utf8)) ?? ""
        check(!text.isEmpty, "zh-Hans strings missing at \(strings)")
        for key in OnboardingPlan.localizedKeys {
            check(text.contains("\"\(key)\" = "), "missing zh-Hans key: \(key)")
        }
        if let noneLine = text.split(separator: "\n").first(where: { $0.contains(OnboardingPlan.dictationHintNone) }) {
            check(!noneLine.contains("fn"), "zh-Hans none hint must not say fn")
        }

        if failures.isEmpty {
            print("onboarding regression ok")
        } else {
            for failure in failures { fputs("FAIL \(failure)\n", stderr) }
            exit(1)
        }
    }
}
