import SwiftUI

/// Glass card that edits the key selected on the remote.
struct KeyCard: View {
    @ObservedObject var mappings: KeyMappings
    @Binding var selected: RemoteKey?
    @AppStorage(Hotkey.defaultsKey) private var hotkeyRaw = Hotkey.fn.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("按键").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(selected?.title ?? "选择一个按键").font(.system(size: 20, weight: .bold, design: .rounded))
                        .contentTransition(.opacity)
                }
                Spacer()
                Button("恢复默认") { mappings.reset() }.wandButtonStyle().controlSize(.small)
            }
            if let key = selected {
                editor(for: key).id(key)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "hand.tap.fill").font(.system(size: 22)).foregroundStyle(Color.wandAccent)
                    Text("点击遥控器上的任意按键来设置。按下真实遥控器的键，图上对应的键会亮起。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .wandCard()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: selected)
    }

    @ViewBuilder
    private func editor(for key: RemoteKey) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch key.role {
            case .fixed:
                Text("电源键不可设置。").font(.system(size: 12)).foregroundStyle(.secondary)
            case .dictation:
                Text("按住说话：Wand 会按住下面的快捷键，松开即停止。听写软件里需设置相同的快捷键。")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ChoiceGrid(items: Hotkey.allCases.map { ($0.rawValue, $0.title) }, selection: $hotkeyRaw, columns: 2)
            case .mappable, .systemMedia:
                Text("按下时发送").font(.system(size: 12)).foregroundStyle(.secondary)
                ChoiceGrid(items: KeyAction.allCases.map { ($0.rawValue, $0.title) },
                           selection: Binding(get: { mappings.action(for: key).rawValue },
                                              set: { mappings.set(KeyAction(rawValue: $0) ?? .none, for: key) }),
                           columns: 2)
                if key.role == .systemMedia {
                    Label("这个键目前仍会同时触发系统的音量或播放动作。", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Choices as glass buttons; the chosen one is the prominent, tinted one.
struct ChoiceGrid: View {
    let items: [(id: String, title: String)]
    @Binding var selection: String
    let columns: Int

    var body: some View {
        WandGlassGroup(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(items, id: \.id) { item in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = item.id }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: item.id == selection ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                    }
                    .wandButtonStyle(prominent: item.id == selection)
                    .controlSize(.large)
                }
            }
        }
    }
}
