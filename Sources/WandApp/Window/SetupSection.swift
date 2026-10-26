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
                    SetupStep(number: 1, title: "允许后台服务", done: state.helperApproved || state.microphoneReady,
                              detail: state.microphoneReady ? "运行中，遥控器语音已接入。"
                                  : (state.helperApproved ? "已允许，正在启动…" : state.helperDetail)) {
                        Button("打开登录项设置", action: approveHelper).wandButtonStyle(prominent: true)
                    }
                    SetupStep(number: 2, title: "允许辅助功能", done: state.accessibilityTrusted,
                              detail: state.accessibilityTrusted ? "已允许。" : "用于按住 Siri 时触发听写快捷键，以及把遥控器按键转换成键盘按键。") {
                        Button("打开辅助功能设置", action: openAccessibility).wandButtonStyle(prominent: true)
                    }
                    SetupStep(number: 3, title: "配对遥控器", done: state.remoteConnected && !pairing.isBusy,
                              detail: pairing.message(remoteConnected: state.remoteConnected)) {
                        if pairing.isBusy {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Button("取消") { pairing.cancel() }.wandButtonStyle()
                            }
                        } else {
                            Button("开始配对") { pairing.start() }.wandButtonStyle(prominent: true)
                        }
                    }
                    SetupStep(number: 4, title: "接到你的听写软件", done: false, isHint: true,
                              detail: "麦克风选 “Wand”，按住说话的快捷键设成 \(SiriHold.selected.isNone ? "fn" : SiriHold.selected.shortTitle)（和 Siri 键设置一致）。之后在任何应用里按住 Siri 说话即可。") {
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
                    Text("一切就绪").font(.system(size: 15, weight: .semibold))
                    Text("按住 Siri 键说话，松开即输入。").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(expanded ? "收起" : "详情") { expanded.toggle() }.wandButtonStyle().controlSize(.small)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("开始使用").font(.system(size: 17, weight: .bold, design: .rounded))
                Text("完成下面几步，遥控器就是你的麦克风。").font(.system(size: 12)).foregroundStyle(.secondary)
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
