import SwiftUI

/// The floating remote with keynote-style callouts: a thin line from each mapped key to a glass
/// label that names what it does. Also shows the listening state while Siri is held.
struct RemoteStage: View {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @Binding var selected: RemoteKey?
    @AppStorage(Hotkey.defaultsKey) private var hotkeyRaw = Hotkey.fn.rawValue

    private struct Callout: Identifiable {
        let key: RemoteKey
        let text: String
        let anchor: CGPoint      // stage coordinates
        let side: RemoteLayout.Side
        var labelY: CGFloat
        var id: RemoteKey { key }
    }

    private let labelWidth: CGFloat = 168
    private let labelGap: CGFloat = 34

    var body: some View {
        GeometryReader { geo in
            let size = RemoteLayout.size
            let scale = max(0.55, min(1.1, (geo.size.height - 110) / size.height))
            let origin = CGPoint(x: (geo.size.width - size.width * scale) / 2,
                                 y: (geo.size.height - size.height * scale) / 2 - 10)
            let callouts = makeCallouts(scale: scale, origin: origin)

            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                let bob = 4 * sin(timeline.date.timeIntervalSinceReferenceDate / 2.4)
                ZStack(alignment: .topLeading) {
                    RemoteView(state: state, mappings: mappings, selected: $selected)
                        .scaleEffect(scale, anchor: .topLeading)
                        .offset(x: origin.x, y: origin.y)

                    if state.dictating {
                        ListeningRings(center: point(RemoteLayout.anchor(for: .siri).point, scale, origin), date: timeline.date)
                    }

                    lines(callouts, scale: scale, origin: origin)
                    ForEach(callouts) { label(for: $0, scale: scale, origin: origin) }
                }
                .offset(y: bob)
            }

            VStack {
                Spacer()
                if state.dictating { ListeningPill().transition(.scale.combined(with: .opacity)) }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 22)
            .animation(.spring(response: 0.4, dampingFraction: 0.75), value: state.dictating)
        }
    }

    // MARK: Callouts

    private func point(_ p: CGPoint, _ scale: CGFloat, _ origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale)
    }

    private func makeCallouts(scale: CGFloat, origin: CGPoint) -> [Callout] {
        var items: [Callout] = []
        for key in RemoteKey.allCases {
            let text: String
            if key == .siri {
                text = "按住说话 · \(Hotkey(rawValue: hotkeyRaw)?.shortTitle ?? "fn")"
            } else {
                let action = mappings.action(for: key)
                guard action != .none else { continue }
                text = "\(key.shortTitle)  →  \(action.title)"
            }
            let anchor = RemoteLayout.anchor(for: key)
            let p = point(anchor.point, scale, origin)
            items.append(Callout(key: key, text: text, anchor: p, side: anchor.side, labelY: p.y))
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
                let highlighted = c.key == selected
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
        let highlighted = c.key == selected
        return Text(c.text)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .wandGlass(in: Capsule(), tint: highlighted ? .wandAccent.opacity(0.85) : nil, interactive: true)
            .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = c.key } }
            .frame(width: labelWidth, alignment: c.side == .left ? .trailing : .leading)
            .position(x: c.side == .left ? edge - 14 - labelWidth / 2 : edge + 14 + labelWidth / 2, y: c.labelY)
    }
}

/// Expanding rings around the Siri button while dictating.
private struct ListeningRings: View {
    let center: CGPoint
    let date: Date

    var body: some View {
        let t = date.timeIntervalSinceReferenceDate
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                let progress = (t / 1.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                Circle()
                    .stroke(Color.wandAccent.opacity(0.8 * (1 - progress)), lineWidth: 2)
                    .frame(width: 20 + 90 * progress, height: 20 + 90 * progress)
            }
        }
        .position(center)
        .allowsHitTesting(false)
    }
}

/// Floating "listening" capsule with a live-looking level meter.
private struct ListeningPill: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 10) {
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { i in
                        let level = 0.35 + 0.65 * abs(sin(t * 5.3 + Double(i) * 0.9) * cos(t * 2.1 + Double(i)))
                        Capsule().fill(Color.wandAccent).frame(width: 3, height: 6 + 16 * level)
                    }
                }
                .frame(height: 22)
                Text("正在聆听…").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .wandGlass(in: Capsule(), tint: .wandAccent.opacity(0.25))
        }
    }
}
