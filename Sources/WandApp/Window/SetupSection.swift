import SwiftUI

/// First-run checklist as a glass card. Collapses to a single line once everything is ready.
struct SetupCard: View {
    @ObservedObject var state: AppState
    @ObservedObject var pairing: PairingModel
    let approveHelper: () -> Void
    let openAccessibility: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if !state.allReady || expanded {
                VStack(alignment: .leading, spacing: 16) {
                    SetupStep(number: 1, title: "允许后台服务", done: state.microphoneReady,
                              detail: state.microphoneReady ? "运行中，遥控器语音已接入。" : state.helperDetail) {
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
                    SetupStep(number: 4, title: "在听写软件里选择麦克风", done: false, isHint: true,
                              detail: "在 Wispr Flow 等应用的麦克风设置里选择 “Wand”，然后按住 Siri 键说话。") {
                        EmptyView()
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .wandCard()
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: state.allReady)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: expanded)
    }

    @ViewBuilder
    private var header: some View {
        if state.allReady {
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
            ZStack {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white)
                }
            }
            .frame(width: 26, height: 26)
            .wandGlass(in: Circle(), tint: done ? .green.opacity(0.75) : (isHint ? nil : .wandAccent.opacity(0.7)))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !done { accessory().controlSize(.regular).padding(.top, 2) }
            }
        }
    }
}
