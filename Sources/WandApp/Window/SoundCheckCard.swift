import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Always-available sound check: hold Siri in this window to see the Wand microphone live. Each
/// take becomes an audio clip below; play it, save it, drag it out, or delete it. Nothing plays
/// on its own.
struct SoundCheckCard: View {
    @ObservedObject var tester: MicTester

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("试音").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(status).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("录音", isOn: Binding(get: { tester.armed }, set: { tester.setArmed($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12, weight: .medium))
            }
            if tester.phase == .recording {
                Waveform(values: tester.levels, highlighted: true)
                    .frame(height: 40)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.wandAccent.opacity(0.08)))
            }
            if tester.clips.isEmpty, tester.phase != .recording {
                Text("录下的片段会出现在这里。")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.04)))
            } else {
                VStack(spacing: 6) {
                    ForEach(tester.clips.prefix(4)) { clip in
                        ClipRow(clip: clip, playing: tester.playingID == clip.id,
                                onPlay: { tester.togglePlay(clip) }, onDelete: { tester.delete(clip) })
                    }
                }
            }
        }
        .wandCard()
        .animation(.easeOut(duration: 0.2), value: tester.clips)
        .animation(.easeOut(duration: 0.2), value: tester.phase)
    }

    private var status: String {
        switch tester.phase {
        case .off: return "打开录音后，按住 Siri 说话会录成一段音频。"
        case .ready: return "已就绪：按住 Siri 说话。录音时不会触发听写快捷键。"
        case .recording: return "正在收音…松开 Siri 结束。"
        case .heard: return "录好了一段。这就是听写软件从 “Wand” 麦克风听到的声音。"
        case .silent: return "没有收到声音。确认遥控器已连接，按住 Siri 后再开口。"
        case .noPermission: return "需要麦克风权限：系统设置 › 隐私与安全性 › 麦克风 里允许 Wand。"
        case .noDevice: return "找不到 “Wand” 麦克风，请先完成后台服务设置。"
        }
    }
}

/// One recorded clip: play/stop, waveform, length and time; ⋯ to save, reveal or delete; draggable.
struct ClipRow: View {
    let clip: MicTester.Clip
    let playing: Bool
    let onPlay: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPlay) {
                Image(systemName: playing ? "stop.fill" : "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(playing ? Color.wandAccent : Color.black.opacity(0.07)))
                    .foregroundStyle(playing ? Color.white : Color.primary)
            }
            .buttonStyle(.plain)
            Waveform(values: clip.waveform, highlighted: playing).frame(height: 22)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Self.duration(clip.duration)).font(.system(size: 11, weight: .medium).monospacedDigit())
                Text(clip.date, style: .time).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Menu {
                Button("存储为…") { save() }
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
                Divider()
                Button("删除", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).frame(width: 20, height: 20)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.7)))
        .onDrag { NSItemProvider(contentsOf: clip.url) ?? NSItemProvider() }
        .help("拖到别处可导出这段音频")
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = clip.url.lastPathComponent
        panel.allowedContentTypes = [.wav]
        guard panel.runModal() == .OK, let target = panel.url else { return }
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.copyItem(at: clip.url, to: target)
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Level bars, centred vertically.
struct Waveform: View {
    let values: [Float]
    let highlighted: Bool

    var body: some View {
        GeometryReader { geo in
            let count = max(values.count, 1)
            let barWidth = max(1.5, geo.size.width / CGFloat(count) - 1.5)
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    Capsule()
                        .fill(highlighted ? Color.wandAccent : Color.wandAccent.opacity(0.5))
                        .frame(width: barWidth, height: max(2, geo.size.height * CGFloat(value)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
        }
        .animation(.linear(duration: 0.05), value: values)
    }
}
