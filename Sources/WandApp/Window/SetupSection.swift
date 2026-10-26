import SwiftUI

/// First-run checklist as a glass card. Collapses to a single line once everything is ready.
struct SetupCard: View {
    @ObservedObject var state: AppState
    @ObservedObject var pairing: PairingModel
    let approveHelper: () -> Void
    let openAccessibility: () -> Void
    @State private var expanded = false

    private var ready: Bool { state.allReady }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            // One continuous motion: the steps stay in place and the card's edge covers or reveals
            // them as it resizes, with the fade on the same spring.
            Collapsible(isExpanded: !ready || expanded) {
                VStack(alignment: .leading, spacing: 16) {
                    SetupStep(number: 1, title: L("Allow the background service"), done: state.helperApproved || state.microphoneReady,
                              detail: state.microphoneReady ? L("Running; the remote's voice is connected.")
                                  : (state.helperApproved ? L("Allowed, starting…") : state.helperDetail)) {
                        Button(L("Open Login Items Settings"), action: approveHelper).wandButtonStyle(prominent: true)
                    }
                    SetupStep(number: 2, title: L("Allow Accessibility"), done: state.accessibilityTrusted,
                              detail: state.accessibilityTrusted ? L("Allowed.") : L("Used to press the dictation shortcut while Siri is held, and to turn remote buttons into keyboard keys.")) {
                        Button(L("Open Accessibility Settings"), action: openAccessibility).wandButtonStyle(prominent: true)
                    }
                    SetupStep(number: 3, title: L("Pair the remote"), done: state.remoteConnected && !pairing.isBusy,
                              detail: pairing.message(remoteConnected: state.remoteConnected)) {
                        if pairing.isBusy {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Button(L("Cancel")) { pairing.cancel() }.wandButtonStyle()
                            }
                        } else {
                            Button(L("Start Pairing")) { pairing.start() }.wandButtonStyle(prominent: true)
                        }
                    }
                    SetupStep(number: 4, title: L("Connect your dictation app"), done: false, isHint: true,
                              detail: String(format: L("Choose “Wand” as the microphone and set the push-to-talk shortcut to %@ (same as the Siri key). Then hold Siri to talk in any app."), SiriHold.selected.isNone ? "fn" : SiriHold.selected.shortTitle)) {
                        EmptyView()
                    }
                }
                .padding(.top, 16)
            }
        }
        .wandCard()
        .animation(.spring(response: 0.45, dampingFraction: 0.9), value: ready)
        .animation(.spring(response: 0.45, dampingFraction: 0.9), value: expanded)
    }

    @ViewBuilder
    private var header: some View {
        if ready {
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
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !done { accessory().controlSize(.regular).padding(.top, 2) }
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
