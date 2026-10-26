import AppKit
import SwiftUI

/// The floating remote with keynote-style callouts: a thin line from each mapped key to a glass
/// label that names what it does. Also shows the listening state while Siri is held.
struct RemoteStage: View {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @ObservedObject var micTester: MicTester
    @Binding var selected: RemoteKey?
    @AppStorage(Hotkey.defaultsKey) private var hotkeyRaw = Hotkey.fn.rawValue

    private struct Callout: Identifiable {
        let key: RemoteKey
        /// Small grey prefix naming the button (nil for prompts); the line already points at it.
        let name: String?
        /// What the button does, in bold.
        let value: String
        let anchor: CGPoint      // stage coordinates
        let side: RemoteLayout.Side
        var labelY: CGFloat
        var id: RemoteKey { key }
    }

    @State private var sparkles = SparkleSystem()
    /// Effects only play while Wand is the frontmost app; nobody sees them otherwise.
    @State private var appActive = NSApplication.shared.isActive
    @State private var previousPressed: RemoteButton = []

    private let labelWidth: CGFloat = 168
    private let labelGap: CGFloat = 34

    var body: some View {
        GeometryReader { geo in
            let size = RemoteLayout.size
            // Body centred vertically, with equal margins: room for the stars above the tip and the
            // listening pill below.
            let margin: CGFloat = 100
            let body = RemoteLayout.body
            let scale = max(0.5, min(1.0, (geo.size.height - 2 * margin) / body.height))
            let origin = CGPoint(x: (geo.size.width - size.width * scale) / 2,
                                 y: (geo.size.height - body.height * scale) / 2 - body.minY * scale)
            let callouts = makeCallouts(scale: scale, origin: origin)

            ZStack(alignment: .topLeading) {
                RemoteView(state: state, mappings: mappings, selected: $selected)
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(x: origin.x, y: origin.y)
                if micTester.phase == .ready {
                    SiriBeacon(center: point(CGPoint(x: RemoteLayout.siri.midX, y: RemoteLayout.siri.midY), scale, origin), scale: scale)
                }
                lines(callouts, scale: scale, origin: origin)
                ForEach(callouts) { label(for: $0, scale: scale, origin: origin) }
                // Stars from the wand's tip. Redrawn only while stars fly or while dictating; idle is paused.
                let dictatingVisible = state.dictating && appActive
                TimelineView(.animation(minimumInterval: 1.0 / 60,
                                        paused: !dictatingVisible && !sparkles.isActive(now: Date().timeIntervalSinceReferenceDate))) { timeline in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    SparkleCanvas(system: sparkles, now: now, streaming: dictatingVisible, scale: scale, origin: origin)
                }
                .allowsHitTesting(false)
            }

            VStack {
                Spacer()
                if state.dictating {
                    ListeningPill(levels: micTester.phase == .recording ? micTester.levels : nil)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 22)
            .animation(.spring(response: 0.4, dampingFraction: 0.75), value: state.dictating)

        }
        // Like a wand, the light always comes from the tip: any key going down on the real remote
        // (while Wand is frontmost) sends a burst of stars out of the top of the remote.
        .onChange(of: state.pressed) { pressed in
            if appActive, !pressed.subtracting(previousPressed).isEmpty {
                sparkles.burst(now: Date().timeIntervalSinceReferenceDate)
            }
            previousPressed = pressed
        }
        // Picking a key on screen casts the same stars.
        .onChange(of: selected) { key in
            if key != nil { sparkles.burst(now: Date().timeIntervalSinceReferenceDate) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in appActive = true }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in appActive = false }
    }

    // MARK: Callouts

    private func point(_ p: CGPoint, _ scale: CGFloat, _ origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale)
    }

    private func makeCallouts(scale: CGFloat, origin: CGPoint) -> [Callout] {
        var items: [Callout] = []
        for key in RemoteKey.allCases {
            let name: String?
            let value: String
            if key == .siri {
                // Like every other key: no callout when Siri sends nothing besides opening the mic.
                if micTester.phase == .ready {
                    name = nil
                    value = L("Hold here to record")
                } else {
                    let hold = SiriHold(encoded: hotkeyRaw)
                    guard !hold.isNone else { continue }
                    name = "Siri"
                    value = String(format: L("hold %@"), hold.shortTitle)
                }
            } else {
                let binding = mappings.binding(for: key)
                guard !binding.isNone else { continue }
                name = key.shortTitle
                value = binding.title
            }
            let anchor = RemoteLayout.anchor(for: key)
            let p = point(anchor.point, scale, origin)
            items.append(Callout(key: key, name: name, value: value, anchor: p, side: anchor.side, labelY: p.y))
        }
        // Keep labels on each side at least 34 pt apart.
        for side in [RemoteLayout.Side.left, .right] {
            let indices = items.indices.filter { items[$0].side == side }.sorted { items[$0].labelY < items[$1].labelY }
            var lastY = -CGFloat.infinity
            for i in indices {
                items[i].labelY = max(items[i].labelY, lastY + labelGap)
                lastY = items[i].labelY
            }
        }
        return items
    }

    private func bodyEdge(_ side: RemoteLayout.Side, _ scale: CGFloat, _ origin: CGPoint) -> CGFloat {
        let body = RemoteLayout.body
        return origin.x + (side == .left ? body.minX - 18 : body.maxX + 26) * scale
    }

    private func lines(_ callouts: [Callout], scale: CGFloat, origin: CGPoint) -> some View {
        Canvas { context, _ in
            for c in callouts {
                let edge = bodyEdge(c.side, scale, origin)
                let labelEdge = c.side == .left ? edge - 14 : edge + 14
                var path = Path()
                path.move(to: CGPoint(x: labelEdge, y: c.labelY))
                path.addLine(to: CGPoint(x: edge, y: c.labelY))
                path.addLine(to: c.anchor)
                let highlighted = c.key == selected || (c.key == .siri && micTester.phase == .ready)
                context.stroke(path, with: .color(highlighted ? .wandAccent : .black.opacity(0.35)),
                               style: StrokeStyle(lineWidth: highlighted ? 1.6 : 1, lineCap: .round, lineJoin: .round))
                let dot = Path(ellipseIn: CGRect(x: c.anchor.x - 3, y: c.anchor.y - 3, width: 6, height: 6))
                context.fill(dot, with: .color(highlighted ? .wandAccent : .black.opacity(0.55)))
            }
        }
        .allowsHitTesting(false)
    }

    private func label(for c: Callout, scale: CGFloat, origin: CGPoint) -> some View {
        let edge = bodyEdge(c.side, scale, origin)
        let highlighted = c.key == selected || (c.key == .siri && micTester.phase == .ready)
        return HStack(spacing: 6) {
            if let name = c.name {
                Text(name).font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(highlighted ? Color.white.opacity(0.75) : Color.secondary)
            }
            Text(c.value).font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(highlighted ? Color.white : Color.primary)
        }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background { if highlighted { Capsule().fill(Color.wandAccent) } }   // solid: glass tint washes out
            .wandGlass(in: Capsule(), interactive: true)
            .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = c.key } }
            .frame(width: labelWidth, alignment: c.side == .left ? .trailing : .leading)
            .position(x: c.side == .left ? edge - 14 - labelWidth / 2 : edge + 14 + labelWidth / 2, y: c.labelY)
    }
}

/// Floating "listening" capsule. With `levels` it shows the real input level of the Wand
/// microphone; without (Wand not frontmost or no permission) a gentle placeholder animation.
private struct ListeningPill: View {
    let levels: [Float]?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: levels != nil)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 10) {
                HStack(spacing: 3) {
                    ForEach(0..<12, id: \.self) { i in
                        let level: Double = levels.map { Double($0[$0.count - 12 + i]) }
                            ?? 0.35 + 0.65 * abs(sin(t * 5.3 + Double(i) * 0.9) * cos(t * 2.1 + Double(i)))
                        Capsule().fill(Color.wandAccent).frame(width: 3, height: 4 + 18 * level)
                    }
                }
                .frame(height: 22)
                .animation(.linear(duration: 0.05), value: levels ?? [])
                Text(L("Listening…")).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .wandGlass(in: Capsule(), tint: .wandAccent.opacity(0.25))
        }
    }
}


/// Breathing ring around the Siri key while the sound check waits for a press.
private struct SiriBeacon: View {
    let center: CGPoint
    let scale: CGFloat
    @State private var on = false

    var body: some View {
        Capsule()
            .stroke(Color.wandAccent, lineWidth: 2.5)
            .frame(width: 26 * scale, height: (RemoteLayout.siri.height + 22) * scale)
            .scaleEffect(on ? 1.18 : 0.95)
            .opacity(on ? 0.25 : 0.9)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: on)
            .position(center)
            .allowsHitTesting(false)
            .onAppear { on = true }
    }
}
