import AppKit
import SwiftUI

/// Card that edits the key selected on the remote. Organised like a macOS shortcut setting:
/// one shortcut field (click to record, ⊗ to clear), then a row of common presets.
struct KeyCard: View {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @Binding var selected: RemoteKey?
    @AppStorage(Hotkey.defaultsKey) private var hotkeyRaw = Hotkey.fn.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("按键").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Text(selected?.title ?? "选择一个按键").font(.system(size: 20, weight: .bold, design: .rounded))
                }
                Spacer()
                Button("恢复默认") { mappings.reset(); hotkeyRaw = Hotkey.fn.rawValue }
                    .wandButtonStyle().controlSize(.small)
            }
            if let key = selected {
                editor(for: key).id(key)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "hand.tap.fill").font(.system(size: 22)).foregroundStyle(Color.wandAccent)
                    Text("点击遥控器上的任意按键来设置。按下真实遥控器的键，图上对应的键会亮起。")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .wandCard()
        .animation(.easeOut(duration: 0.2), value: selected)
    }

    @ViewBuilder
    private func editor(for key: RemoteKey) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch key.role {
            case .fixed:
                Text("电源键不可设置。").font(.system(size: 12)).foregroundStyle(.secondary)
            case .dictation:
                let hold = SiriHold(encoded: hotkeyRaw)
                SiriFlow(active: state.dictating, holdTitle: hold.isNone ? nil : hold.shortTitle)
                sectionLabel("按住时同时发送")
                ShortcutField(title: hold.isNone ? nil : hold.shortTitle, placeholder: "不发送",
                              onRecord: { hotkeyRaw = $0.encoded },
                              onClear: { hotkeyRaw = Hotkey.none.rawValue })
                PresetPills(items: Hotkey.allCases.filter { $0 != .none }.map { ($0.rawValue, $0.shortTitle) },
                            selection: hotkeyRaw, onPick: { hotkeyRaw = $0 })
                footnote(hold.isNone
                         ? "按住 Siri 时只有遥控器开麦，不发送任何按键。"
                         : "按住 Siri 时遥控器开麦，同时按住这个键，松开一起停止。听写软件里的按住说话快捷键要设成同一个键。")
            case .mappable, .systemMedia:
                let binding = mappings.binding(for: key)
                sectionLabel("按下时发送")
                ShortcutField(title: binding.isNone ? nil : binding.title, placeholder: "不映射",
                              onRecord: { mappings.set(.custom($0), for: key) },
                              onClear: { mappings.set(.none, for: key) })
                PresetPills(items: KeyAction.allCases.filter { $0 != .none }.map { ($0.rawValue, $0.shortTitle) },
                            selection: binding.encoded,
                            onPick: { mappings.set(KeyBinding(encoded: $0) ?? .none, for: key) })
                if key.role == .systemMedia {
                    Label(key == .power ? "macOS 可能同时把它当作电源键处理（例如弹出睡眠对话框），尚未验证。"
                                        : "这个键目前仍会同时触发系统的音量或播放动作。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A shortcut field like the ones in System Settings: shows what is sent, click to record a new
/// combination (or a single modifier key), ⊗ to clear. Esc cancels recording. While recording,
/// key events are captured by Wand's window and not passed on.
struct ShortcutField: View {
    let title: String?
    let placeholder: String
    let onRecord: (Shortcut) -> Void
    let onClear: () -> Void

    @State private var recording = false
    @State private var monitor: Any?
    @State private var lonelyModifier: UInt16?

    var body: some View {
        HStack(spacing: 8) {
            if recording {
                Circle().fill(Color.red).frame(width: 7, height: 7)
                Text("按下组合键或修饰键…").font(.system(size: 13)).foregroundStyle(Color.wandAccent)
                Spacer()
                Text("Esc 取消").font(.system(size: 11)).foregroundStyle(.secondary)
            } else if let title {
                Text(title).font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Text("点击录制").font(.system(size: 11)).foregroundStyle(.secondary)
                Button(action: onClear) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("清除")
            } else {
                Text(placeholder).font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer()
                Text("点击录制").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 38)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .stroke(recording ? Color.wandAccent : Color.black.opacity(0.12), lineWidth: recording ? 2 : 0.75))
        .contentShape(Rectangle())
        .onTapGesture { recording ? stop() : start() }
        .onDisappear { stop() }
        .animation(.easeOut(duration: 0.12), value: recording)
    }

    private func start() {
        recording = true
        lonelyModifier = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53, modifiers.isEmpty { stop(); return }   // bare Esc cancels
            lonelyModifier = nil
            onRecord(Shortcut(event: event))
            stop()
        case .flagsChanged:
            guard let modifier = Shortcut.modifierKeys[event.keyCode] else { return }
            let isDown = event.modifierFlags.contains(NSEvent.ModifierFlags(rawValue: UInt(modifier.flag.rawValue)))
            if isDown {
                lonelyModifier = event.keyCode
            } else if lonelyModifier == event.keyCode {
                // Pressed and released with no other key: the modifier itself is the shortcut.
                onRecord(Shortcut(keyCode: event.keyCode, modifiers: 0, keyLabel: ""))
                stop()
            }
        default:
            break
        }
    }
}

/// "常用" row: compact pills sized to their text, wrapping onto more lines when needed.
struct PresetPills: View {
    let items: [(id: String, title: String)]
    let selection: String
    let onPick: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("常用").font(.system(size: 11)).foregroundStyle(.secondary).frame(height: 24)
            FlowLayout(spacing: 6) {
                ForEach(items, id: \.id) { item in
                    let chosen = item.id == selection
                    Text(item.title)
                        .font(.system(size: 11, weight: chosen ? .semibold : .regular))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(chosen ? Color.wandAccent : Color.black.opacity(0.06)))
                        .foregroundStyle(chosen ? Color.white : Color.primary)
                        .contentShape(Capsule())
                        .onTapGesture { onPick(item.id) }
                }
            }
        }
    }
}

/// Left-aligned wrapping layout.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let gap: CGFloat = rows[rows.count - 1].indices.isEmpty ? 0 : spacing
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += gap + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

/// How holding Siri works, lit up live while Siri is held:
/// Siri → remote mic → "Wand" microphone, and at the same time → the held key → dictation app.
struct SiriFlow: View {
    let active: Bool
    let holdTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                node("按住 Siri", symbol: "mic.fill")
                arrow
                node("遥控器收音", symbol: "waveform")
                arrow
                node("“Wand” 麦克风", symbol: "mic.circle")
            }
            HStack(spacing: 6) {
                Text("同时").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                arrow
                if let holdTitle {
                    node("按住 \(holdTitle)", symbol: "keyboard")
                    arrow
                    node("听写软件开始听写", symbol: "text.bubble")
                } else {
                    node("不发送按键", symbol: "nosign", dim: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.04)))
        .animation(.easeOut(duration: 0.15), value: active)
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold))
            .foregroundStyle(active ? Color.wandAccent : Color.secondary.opacity(0.6))
    }

    private func node(_ text: String, symbol: String, dim: Bool = false) -> some View {
        let lit = active && !dim
        return HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
            Text(text).font(.system(size: 10, weight: .medium)).lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(Capsule().fill(lit ? Color.wandAccent : Color.white.opacity(0.8)))
        .foregroundStyle(lit ? Color.white : (dim ? Color.secondary : Color.primary))
    }
}
