import SwiftUI

/// The Wand window: a frosted-glass backdrop, the floating remote with callouts, a glass status bar on
/// top and glass cards for setup and key settings on the right.
struct MainView: View {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @ObservedObject var pairing: PairingModel
    @ObservedObject var micTester: MicTester
    let approveHelper: () -> Void
    let openAccessibility: () -> Void
    let retryHelper: () -> Void

    @State private var selected: RemoteKey?

    var body: some View {
        ZStack {
            FrostedBackground()
            HStack(alignment: .top, spacing: 0) {
                RemoteStage(state: state, mappings: mappings, micTester: micTester, selected: $selected)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        SetupCard(state: state, pairing: pairing,
                                  approveHelper: approveHelper, openAccessibility: openAccessibility,
                                  retryHelper: retryHelper)
                        SoundCheckCard(tester: micTester)
                        KeyCard(state: state, mappings: mappings, selected: $selected)
                    }
                    // Just clear the title bar; the problem chips float over the content.
                    .padding(.top, 38)
                    .padding(.bottom, 24)
                }
                .frame(width: 370)
                .padding(.trailing, 22)
            }
            VStack {
                StatusBar(state: state).padding(.top, 8)
                Spacer()
            }
        }
        .frame(minWidth: 940, minHeight: 700)
        .preferredColorScheme(.light)
    }
}

/// Problems only: one glass chip per thing that is not ready (remote, microphone, Accessibility).
/// Hidden entirely once everything works; listening is shown by the pill under the remote.
private struct StatusBar: View {
    @ObservedObject var state: AppState

    private var problems: [(id: String, symbol: String, text: String)] {
        var items: [(String, String, String)] = []
        if !state.remoteConnected { items.append(("remote", "appletvremote.gen4", L("Remote not connected"))) }
        if !state.microphoneReady { items.append(("mic", "mic.slash.fill", L("Microphone not ready"))) }
        if !state.accessibilityTrusted { items.append(("ax", "accessibility", L("Accessibility permission needed"))) }
        return items
    }

    var body: some View {
        WandGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(problems, id: \.id) { item in
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                        Text(item.text).font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .wandGlass(in: Capsule())
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: problems.map(\.id))
    }
}
