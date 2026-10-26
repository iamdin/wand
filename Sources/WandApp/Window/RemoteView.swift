import SwiftUI

/// Geometry of the drawing, in points, modelled on the A2854 (about 35 × 136 mm).
enum RemoteLayout {
    static let size = CGSize(width: 260, height: 720)
    static let body = CGRect(x: 40, y: 10, width: 180, height: 700)
    static let padCenter = CGPoint(x: 130, y: 190)
    static let padOuter: CGFloat = 74
    static let padInner: CGFloat = 40
    static let power = CGPoint(x: 182, y: 54)
    static let back = CGPoint(x: 92, y: 320)
    static let tv = CGPoint(x: 168, y: 320)
    static let playPause = CGPoint(x: 92, y: 392)
    static let mute = CGPoint(x: 92, y: 464)
    static let volume = CGRect(x: 142, y: 366, width: 52, height: 124)
    static let siri = CGRect(x: 216, y: 168, width: 9, height: 64)
    static let button: CGFloat = 52

    enum Side { case left, right }

    /// Where a callout line ends on the drawing, and which side its label sits on.
    static func anchor(for key: RemoteKey) -> (point: CGPoint, side: Side) {
        let mid = (padInner + padOuter) / 2
        switch key {
        case .power: return (CGPoint(x: power.x + 13, y: power.y), .right)
        case .up: return (CGPoint(x: padCenter.x, y: padCenter.y - mid), .left)
        case .down: return (CGPoint(x: padCenter.x, y: padCenter.y + mid), .left)
        case .left: return (CGPoint(x: padCenter.x - mid, y: padCenter.y), .left)
        case .right: return (CGPoint(x: padCenter.x + mid, y: padCenter.y), .right)
        case .select: return (CGPoint(x: padCenter.x - 26, y: padCenter.y + 22), .left)
        case .back: return (CGPoint(x: back.x - 26, y: back.y), .left)
        case .tv: return (CGPoint(x: tv.x + 26, y: tv.y), .right)
        case .playPause: return (CGPoint(x: playPause.x - 26, y: playPause.y), .left)
        case .mute: return (CGPoint(x: mute.x - 26, y: mute.y), .left)
        case .volumeUp: return (CGPoint(x: volume.maxX, y: volume.minY + 31), .right)
        case .volumeDown: return (CGPoint(x: volume.maxX, y: volume.maxY - 31), .right)
        case .siri: return (CGPoint(x: siri.maxX, y: siri.midY), .right)
        }
    }
}

extension Color {
    static let wandAccent = Color(red: 0.36, green: 0.66, blue: 1.0)
}

/// The remote as a physical object: brushed aluminium body, glossy black keys. Every key is
/// tappable (selects it for editing), reacts to hover and glows while held on the real remote.
struct RemoteView: View {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @Binding var selected: RemoteKey?

    private typealias L = RemoteLayout

    var body: some View {
        ZStack {
            floorShadow
            remoteBody
            clickpad
            CircleKey(key: .power, symbol: "power", center: L.power, diameter: 26, style: style)
            CircleKey(key: .back, symbol: "chevron.left", center: L.back, diameter: L.button, style: style)
            CircleKey(key: .tv, symbol: "tv", center: L.tv, diameter: L.button, style: style)
            CircleKey(key: .playPause, symbol: "playpause.fill", center: L.playPause, diameter: L.button, style: style)
            CircleKey(key: .mute, symbol: "speaker.slash.fill", center: L.mute, diameter: L.button, style: style)
            volumeRocker
            siriButton
        }
        .frame(width: L.size.width, height: L.size.height)
    }

    private var style: KeyStyle { KeyStyle(state: state, mappings: mappings, selected: $selected) }

    private var floorShadow: some View {
        Ellipse()
            .fill(.black.opacity(0.55))
            .frame(width: 170, height: 34)
            .blur(radius: 18)
            .position(x: L.body.midX + 14, y: L.body.maxY + 4)
    }

    private var remoteBody: some View {
        let shape = RoundedRectangle(cornerRadius: 46, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [Color(white: 0.96), Color(white: 0.84), Color(white: 0.72)],
                                 startPoint: .top, endPoint: .bottom))
            // Rounded aluminium sides catch less light.
            .overlay(shape.fill(LinearGradient(stops: [
                .init(color: .black.opacity(0.22), location: 0),
                .init(color: .clear, location: 0.14),
                .init(color: .white.opacity(0.18), location: 0.32),
                .init(color: .clear, location: 0.6),
                .init(color: .black.opacity(0.26), location: 1),
            ], startPoint: .leading, endPoint: .trailing)))
            // Specular sweep near the top.
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.75), .clear],
                                               startPoint: .top, endPoint: .init(x: 0.5, y: 0.25))))
            .overlay(shape.stroke(LinearGradient(colors: [.white, .white.opacity(0.1), .black.opacity(0.25)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.45), radius: 30, x: 10, y: 24)
            .frame(width: L.body.width, height: L.body.height)
            .position(x: L.body.midX, y: L.body.midY)
    }

    private var clickpad: some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.04))
                .overlay(Circle().stroke(LinearGradient(colors: [.black.opacity(0.6), .white.opacity(0.6)],
                                                        startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
                .frame(width: L.padOuter * 2 + 6, height: L.padOuter * 2 + 6)
                .position(L.padCenter)
            PadSegment(key: .right, angle: 0, style: style)
            PadSegment(key: .down, angle: 90, style: style)
            PadSegment(key: .left, angle: 180, style: style)
            PadSegment(key: .up, angle: 270, style: style)
            CircleKey(key: .select, symbol: nil, center: L.padCenter, diameter: L.padInner * 2 - 4, style: style)
        }
    }

    private var volumeRocker: some View {
        VStack(spacing: 0) {
            VolumeHalf(key: .volumeUp, symbol: "plus", style: style)
            Rectangle().fill(.black.opacity(0.6)).frame(height: 1)
            VolumeHalf(key: .volumeDown, symbol: "minus", style: style)
        }
        .frame(width: L.volume.width, height: L.volume.height)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1.5)
        .position(x: L.volume.midX, y: L.volume.midY)
    }

    private var siriButton: some View {
        let isPressed = state.pressed.contains(.siri) || state.dictating
        let isSelected = selected == .siri
        return Capsule()
            .fill(isPressed ? AnyShapeStyle(Color.wandAccent)
                  : AnyShapeStyle(LinearGradient(colors: [Color(white: isSelected ? 0.55 : 0.78), Color(white: 0.5)],
                                                 startPoint: .leading, endPoint: .trailing)))
            .overlay(Capsule().stroke(isSelected ? Color.wandAccent : .clear, lineWidth: 2))
            .frame(width: L.siri.width, height: L.siri.height)
            .shadow(color: isPressed ? .wandAccent : .clear, radius: 12)
            .frame(width: 34, height: L.siri.height + 16)
            .contentShape(Rectangle())
            .onTapGesture { selected = .siri }
            .position(x: L.siri.midX + 6, y: L.siri.midY)
    }
}

/// Shared look: idle, hovered, selected (editing) and pressed (held on the real remote).
struct KeyStyle {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @Binding var selected: RemoteKey?

    func isPressed(_ key: RemoteKey) -> Bool { state.pressed.contains(key.button) }
    func isSelected(_ key: RemoteKey) -> Bool { selected == key }
    func badge(_ key: RemoteKey) -> String { mappings.action(for: key).badge }

    func fill(_ key: RemoteKey, hovering: Bool) -> AnyShapeStyle {
        if isPressed(key) {
            return AnyShapeStyle(LinearGradient(colors: [Color.wandAccent.opacity(0.95), Color(red: 0.2, green: 0.4, blue: 0.95)],
                                                startPoint: .top, endPoint: .bottom))
        }
        let top = isSelected(key) ? 0.34 : (hovering ? 0.27 : 0.2)
        return AnyShapeStyle(LinearGradient(colors: [Color(white: top), Color(white: 0.05)], startPoint: .top, endPoint: .bottom))
    }

    func select(_ key: RemoteKey) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = key }
    }
}

struct CircleKey: View {
    let key: RemoteKey
    let symbol: String?
    let center: CGPoint
    let diameter: CGFloat
    let style: KeyStyle
    @State private var hovering = false

    var body: some View {
        let selected = style.isSelected(key)
        Circle()
            .fill(style.fill(key, hovering: hovering))
            .overlay(Circle().stroke(LinearGradient(colors: [.white.opacity(0.3), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
            .overlay(Circle().stroke(selected ? Color.wandAccent : .clear, lineWidth: 2.5).padding(-3))
            .overlay {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: diameter * 0.34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                } else if !style.badge(key).isEmpty {
                    Text(style.badge(key)).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(Color.wandAccent)
                }
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: style.isPressed(key) ? .wandAccent.opacity(0.9) : .black.opacity(0.35),
                    radius: style.isPressed(key) ? 16 : 2, y: style.isPressed(key) ? 0 : 1.5)
            .scaleEffect(style.isPressed(key) ? 0.94 : (hovering ? 1.04 : 1))
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: style.isPressed(key))
            .animation(.easeOut(duration: 0.15), value: hovering)
            .contentShape(Circle())
            .onHover { hovering = $0 }
            .onTapGesture { style.select(key) }
            .position(center)
    }
}

/// One quarter of the clickpad ring, centred on `angle` (0° = right, 90° = down).
struct PadSegment: View {
    let key: RemoteKey
    let angle: Double
    let style: KeyStyle
    @State private var hovering = false

    private typealias L = RemoteLayout

    var body: some View {
        let shape = RingSegment(center: L.padCenter, inner: L.padInner, outer: L.padOuter,
                                start: angle - 44, end: angle + 44)
        let radians = angle * .pi / 180
        let mid = (L.padInner + L.padOuter) / 2
        let markPoint = CGPoint(x: L.padCenter.x + cos(radians) * mid, y: L.padCenter.y + sin(radians) * mid)
        ZStack {
            shape.fill(style.fill(key, hovering: hovering))
            shape.stroke(style.isSelected(key) ? Color.wandAccent : .clear, lineWidth: 2.5)
            Group {
                if style.badge(key).isEmpty {
                    Circle().fill(.white.opacity(0.6)).frame(width: 5, height: 5)
                } else {
                    Text(style.badge(key)).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(Color.wandAccent)
                }
            }
            .position(markPoint)
            .allowsHitTesting(false)
        }
        .shadow(color: style.isPressed(key) ? .wandAccent.opacity(0.9) : .clear, radius: 14)
        .contentShape(shape)
        .onHover { hovering = $0 }
        .onTapGesture { style.select(key) }
    }
}

struct VolumeHalf: View {
    let key: RemoteKey
    let symbol: String
    let style: KeyStyle
    @State private var hovering = false

    var body: some View {
        ZStack {
            Rectangle().fill(style.fill(key, hovering: hovering))
            Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(.white.opacity(0.94))
            if style.isSelected(key) { Rectangle().stroke(Color.wandAccent, lineWidth: 4) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { style.select(key) }
    }
}

struct RingSegment: Shape {
    let center: CGPoint
    let inner: CGFloat
    let outer: CGFloat
    let start: Double
    let end: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(center: center, radius: outer, startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
        path.addArc(center: center, radius: inner, startAngle: .degrees(end), endAngle: .degrees(start), clockwise: true)
        path.closeSubpath()
        return path
    }
}
