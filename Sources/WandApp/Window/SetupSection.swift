import AppKit
import SwiftUI

/// First-run checklist as a glass card. Collapses to a single line once the user's steps are done.
struct SetupCard: View {
    @ObservedObject var state: AppState
    @ObservedObject var pairing: PairingModel
    let approveHelper: () -> Void
    let openAccessibility: () -> Void
    let retryHelper: () -> Void
    @State private var expanded = false
    @AppStorage(Hotkey.defaultsKey) private var hotkeyRaw = Hotkey.fn.rawValue
    @AppStorage(Accessibility.promptedDefaultsKey) private var accessibilityPrompted = false

    private var input: OnboardingPlan.Input {
        OnboardingPlan.Input(helperApproved: state.helperApproved, microphoneReady: state.microphoneReady,
                             accessibilityTrusted: state.accessibilityTrusted, remoteConnected: state.remoteConnected,
                             pairing: pairing.pairingGate)
    }

    private var ready: Bool { OnboardingPlan.collapsesAutomaticSteps(input) }
    private var action: OnboardingPlan.Action { OnboardingPlan.next(input) }
    private var hold: SiriHold { SiriHold(encoded: hotkeyRaw) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // One continuous motion: the steps stay in place and the card's edge covers or reveals
            // them as it resizes, with the fade on the same spring.
            Collapsible(isExpanded: !ready || expanded) {
                VStack(alignment: .leading, spacing: 16) {
                    SetupStep(number: 1, title: L("Allow the background service"),
                              done: OnboardingPlan.helperStepDone(input), isCurrent: action == .approveHelper,
                              showsAccessory: !state.helperApproved || action == .retryMicrophone,
                              detail: helperDetail) {
                        if !state.helperApproved {
                            Button(L("Open Login Items Settings"), action: approveHelper).wandButtonStyle(prominent: true)
                        } else {
                            Button(L("Try Again"), action: retryHelper).wandButtonStyle(prominent: action == .retryMicrophone)
                        }
                    }
                    SetupStep(number: 2, title: L("Allow Accessibility"), done: state.accessibilityTrusted,
                              isCurrent: action == .allowAccessibility, showsAccessory: action == .allowAccessibility,
                              detail: state.accessibilityTrusted ? L("Allowed.") : L("Used to press the dictation shortcut while Siri is held, and to turn remote buttons into keyboard keys.")) {
                        Button(accessibilityPrompted ? L("Open Accessibility Settings") : L("Allow Accessibility"),
                               action: openAccessibility).wandButtonStyle(prominent: true)
                    }
                    SetupStep(number: 3, title: L("Pair the remote"), done: state.remoteConnected && !pairing.isBusy,
                              isCurrent: isPairingAction || pairing.isBusy,
                              showsAccessory: isPairingAction || OnboardingPlan.pairingCancelVisible(input),
                              detail: pairing.message(remoteConnected: state.remoteConnected)) {
                        pairingAccessory
                    }
                    dictationStep
                }
                .padding(.top, 16)
            }
            if OnboardingPlan.showsManualGuidanceWhenCollapsed(input) && !expanded {
                dictationStep.padding(.top, 16)
            }
        }
        .wandCard()
        .animation(.spring(response: 0.45, dampingFraction: 0.9), value: ready)
        .animation(.spring(response: 0.45, dampingFraction: 0.9), value: expanded)
        .animation(.spring(response: 0.45, dampingFraction: 0.9), value: action)
    }

    private var helperDetail: String {
        if state.microphoneReady { return L("Running; the remote's voice is connected.") }
        if state.helperApproved { return L("Allowed. The Wand microphone is not ready yet.") }
        return state.helperDetail
    }

    private var dictationDetail: String {
        hold.isNone || hold.shortTitle.isEmpty
            ? L(OnboardingPlan.dictationHintNone)
            : String(format: L(OnboardingPlan.dictationHintFormat), hold.shortTitle)
    }

    private var dictationStep: some View {
        SetupStep(number: 4, title: L("Connect your dictation app"), done: OnboardingPlan.externalAppCompletesSetup,
                  isHint: true, showsAccessory: false, detail: dictationDetail) {
            EmptyView()
        }
    }

    private var isPairingAction: Bool {
        switch action {
        case .startPairing, .waitForPairing, .turnBluetoothOn, .allowBluetooth, .retryPairing: return true
        default: return false
        }
    }

    @ViewBuilder
    private var pairingAccessory: some View {
        switch pairing.state {
        case .bluetoothOff:
            recoveryButtons(url: OnboardingPlan.bluetoothRadioURL) { pairing.start() }
        case .unauthorized:
            recoveryButtons(url: OnboardingPlan.bluetoothPrivacyURL) { pairing.start() }
        case .failed:
            Button(L("Try Again")) { pairing.start() }.wandButtonStyle(prominent: true)
        case .scanning, .connecting, .reading:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Button(L("Cancel")) { pairing.cancel() }.wandButtonStyle()
            }
        default:
            Button(L("Start Pairing")) { pairing.start() }.wandButtonStyle(prominent: true)
        }
    }

    private func recoveryButtons(url: String, retry: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button(L("Open Bluetooth Settings")) { SystemSettings.open(url) }.wandButtonStyle(prominent: true)
            Button(L("Try Again"), action: retry).wandButtonStyle()
        }
    }

    @ViewBuilder
    private var header: some View {
        if OnboardingPlan.showAllSet(input) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: [.wandAccent, Color(red: 0.8, green: 0.5, blue: 1)],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("All set")).font(.system(size: 15, weight: .semibold))
                    Text(L("Hold Siri and talk; release to type.")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(expanded ? L("Hide") : L("Details")) { expanded.toggle() }.wandButtonStyle().controlSize(.small)
            }
        } else if ready {
            HStack(spacing: 12) {
                Image(systemName: "mic")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Almost ready")).font(.system(size: 15, weight: .semibold))
                    Text(L("The background service is allowed. The microphone is still starting.")).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(L("Try Again"), action: retryHelper).wandButtonStyle(prominent: true).controlSize(.small)
                Button(expanded ? L("Hide") : L("Details")) { expanded.toggle() }.wandButtonStyle().controlSize(.small)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Get Started")).font(.system(size: 17, weight: .bold, design: .rounded))
                Text(L("Finish these steps and the remote becomes your microphone.")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }
}

struct SetupStep<Accessory: View>: View {
    let number: Int
    let title: String
    let done: Bool
    var isHint = false
    var isCurrent = false
    var showsAccessory = true
    let detail: String
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Solid badges: glass tints wash out on the light window and hid the checkmarks.
            ZStack {
                Circle().fill(done ? Color.green : (isHint ? Color.clear : Color.wandAccent))
                if isHint { Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1.2) }
                if done {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(isHint ? Color.secondary : Color.white)
                }
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 6) {
                if isCurrent && !done {
                    Text(L("Next")).font(.system(size: 11, weight: .bold)).foregroundStyle(Color.wandAccent)
                }
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if showsAccessory { accessory().controlSize(.regular).padding(.top, 2) }
            }
        }
    }
}

/// Shows or hides its content by animating its height between zero and the content's natural
/// height, clipped at the bottom edge, so the content moves together with the container.
struct Collapsible<Content: View>: View {
    let isExpanded: Bool
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        content()
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geo in
                Color.clear.preference(key: CollapsibleHeightKey.self, value: geo.size.height)
            })
            .onPreferenceChange(CollapsibleHeightKey.self) { height = $0 }
            .frame(height: isExpanded ? height : 0, alignment: .top)
            .clipped()
            .opacity(isExpanded ? 1 : 0)
            .allowsHitTesting(isExpanded)
    }
}

private struct CollapsibleHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Small live level meter.
struct MeterBars: View {
    let levels: [Float]
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule().fill(Color.wandAccent).frame(width: 3, height: 3 + 20 * CGFloat(level))
            }
        }
        .frame(height: 24)
        .animation(.linear(duration: 0.05), value: levels)
    }
}
