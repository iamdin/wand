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
                    Text(L("Sound Check")).font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(status).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle(L("Record"), isOn: Binding(get: { tester.recordRequested }, set: { tester.setArmed($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12, weight: .medium))
            }
            if tester.phase == .noPermission || tester.phase == .noDevice || tester.phase == .unavailable {
                recovery
            }
            if tester.phase == .ready {
                SiriPrompt()
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
            if tester.phase == .recording {
                Waveform(values: tester.levels, highlighted: true)
                    .frame(height: 40)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.wandAccent.opacity(0.08)))
            }
            if tester.clips.isEmpty, tester.phase != .recording {
                Text(L("Recorded clips appear here."))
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

    @ViewBuilder
    private var recovery: some View {
        HStack(spacing: 8) {
            if tester.phase == .noPermission {
                Button(L("Open Microphone Settings")) {
                    SystemSettings.open(OnboardingPlan.microphoneSettingsURL)
                }.wandButtonStyle(prominent: true)
            }
            Button(L("Try Again")) { tester.setArmed(true) }.wandButtonStyle(prominent: tester.phase != .noPermission)
        }
    }

    private var status: String {
        if tester.recordRequested, !tester.armed, tester.phase == .off {
            return L(MicTester.startingMessage)
        }
        switch tester.phase {
        case .off: return L("Turn on Record, then hold Siri and talk to record a clip.")
        case .ready: return L("Ready. While recording is on, the remote sends no keys.")
        case .recording: return L("Listening… release Siri to finish.")
        case .heard: return L("Clip recorded. This is what dictation apps hear from the “Wand” microphone.")
        case .silent: return L("No sound came in. Check the remote is connected, hold Siri, then speak.")
        case .noPermission: return L("Microphone permission needed: allow Wand in System Settings › Privacy & Security › Microphone.")
        case .noDevice: return L("The “Wand” microphone isn't available. Finish setting up the background service first.")
        case .unavailable: return L(MicTester.unavailableMessage)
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
                Button(L("Save As…")) { save() }
                Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([clip.url]) }
                Divider()
                Button(L("Delete"), role: .destructive, action: onDelete)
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
        .help(L("Drag elsewhere to export this clip"))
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

/// Shown once recording is switched on: tells the user the next step is the Siri key.
struct SiriPrompt: View {
    @State private var nudge = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.point.right.fill")
                .font(.system(size: 16))
                .offset(x: nudge ? 3 : -1)
                .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: nudge)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Hold the Siri button on the side of the remote and talk")).font(.system(size: 13, weight: .semibold))
                Text(L("Release to finish; the clip appears below.")).font(.system(size: 11)).opacity(0.85)
            }
            Spacer()
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.wandAccent))
        .onAppear { nudge = true }
    }
}
