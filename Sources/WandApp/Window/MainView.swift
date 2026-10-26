import SwiftUI

/// The Wand window: a frosted-glass backdrop, the floating remote with callouts, a glass status bar on
/// top and glass cards for setup and key settings on the right.
struct MainView: View {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @ObservedObject var pairing: PairingModel
    let approveHelper: () -> Void
    let openAccessibility: () -> Void

    @State private var selected: RemoteKey?

    var body: some View {
        ZStack {
            FrostedBackground()
            HStack(alignment: .top, spacing: 0) {
                RemoteStage(state: state, mappings: mappings, selected: $selected)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 56)
                ScrollView(showsIndicators: false) {
                    WandGlassGroup(spacing: 18) {
                        VStack(spacing: 18) {
                            SetupCard(state: state, pairing: pairing,
                                      approveHelper: approveHelper, openAccessibility: openAccessibility)
                            KeyCard(mappings: mappings, selected: $selected)
                        }
                    }
                    .padding(.top, 70)
                    .padding(.bottom, 24)
                }
                .frame(width: 370)
                .padding(.trailing, 22)
            }
            VStack {
                StatusBar(state: state).padding(.top, 12)
                Spacer()
            }
        }
        .frame(minWidth: 940, minHeight: 700)
        .preferredColorScheme(.light)
    }
}

/// Glass capsule at the top: the wordmark and three live status chips.
private struct StatusBar: View {
    @ObservedObject var state: AppState

    var body: some View {
        WandGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.sparkles")
                        .foregroundStyle(LinearGradient(colors: [.wandAccent, Color(red: 0.85, green: 0.55, blue: 1)],
                                                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    Text("Wand").font(.system(size: 14, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .wandGlass(in: Capsule())
                chip("appletvremote.gen4", state.remoteConnected ? "遥控器已连接" : "遥控器未连接", ok: state.remoteConnected)
                chip(state.dictating ? "waveform" : "mic.fill", state.dictating ? "正在聆听" : (state.microphoneReady ? "麦克风就绪" : "麦克风未就绪"),
                     ok: state.microphoneReady, active: state.dictating)
                chip("accessibility", state.accessibilityTrusted ? "辅助功能" : "需要辅助功能", ok: state.accessibilityTrusted)
            }
        }
    }

    private func chip(_ symbol: String, _ text: String, ok: Bool, active: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? Color.wandAccent : (ok ? Color.green : Color.orange))
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .wandGlass(in: Capsule(), tint: active ? .wandAccent.opacity(0.35) : nil)
    }
}
