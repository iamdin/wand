import SwiftUI

/// The Wand window: a frosted-glass backdrop, a compact identity header, the floating remote with
/// callouts, and glass cards for setup and key settings on the right.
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
        VStack(spacing: 0) {
            IdentityHeader(state: state)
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
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .frame(width: 370)
                .padding(.trailing, 22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { FrostedBackground() }
        .frame(minWidth: 940, minHeight: 700)
        .preferredColorScheme(.light)
    }
}

/// Product name in the title-bar band, clear of the traffic lights. Problem chips sit under it
/// and take real height, so they no longer float over the remote or the cards.
private struct IdentityHeader: View {
    @ObservedObject var state: AppState

    private var problems: [(id: String, symbol: String, text: String)] { windowProblems(state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.wandAccent)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.wandAccent.opacity(0.16)))
                    .wandGlass(in: Circle(), tint: Color.wandAccent.opacity(0.22))
                    .accessibilityHidden(true)
                Text("Wand")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                Text(L("Turn your remote into a microphone"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 12)
            }
            if !problems.isEmpty {
                StatusBar(problems: problems)
            }
        }
        // Zoom button ends at x=69; 88 keeps the mark off the traffic lights in this title-bar band.
        .padding(.leading, 88)
        .padding(.trailing, 22)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: problems.map(\.id))
    }
}

/// Problems only: one glass chip per thing that is not ready (remote, microphone, Accessibility).
/// Hidden entirely once everything works; listening is shown by the pill under the remote.
private func windowProblems(_ state: AppState) -> [(id: String, symbol: String, text: String)] {
    var items: [(String, String, String)] = []
    if !state.remoteConnected { items.append(("remote", "appletvremote.gen4", L("Remote not connected"))) }
    if !state.microphoneReady { items.append(("mic", "mic.slash.fill", L("Microphone not ready"))) }
    if !state.accessibilityTrusted { items.append(("ax", "accessibility", L("Accessibility permission needed"))) }
    return items
}

private struct StatusBar: View {
    let problems: [(id: String, symbol: String, text: String)]

    var body: some View {
        WandGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(problems, id: \.id) { item in
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                        Text(item.text).font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .wandGlass(in: Capsule())
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
