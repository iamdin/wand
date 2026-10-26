import SwiftUI

/// Geometry of the drawing, in points, modelled on the A2854 (about 35 × 136 mm).
enum RemoteLayout {
    // Measured from Apple's product photo of the Siri Remote (apple.com/apple-tv-4k/specs):
    // body 306 × 1190 px scaled to 180 × 700 pt (0.588 pt/px).
    static let size = CGSize(width: 260, height: 720)
    static let body = CGRect(x: 40, y: 10, width: 180, height: 700)
    static let bodyCorner: CGFloat = 24
    static let micSlot = CGPoint(x: 130, y: 45)
    static let power = CGPoint(x: 182, y: 46)
    static let powerDiameter: CGFloat = 30
    static let padCenter = CGPoint(x: 130, y: 156)
    static let padOuter: CGFloat = 80
    static let padInner: CGFloat = 45
    static let padDotRadius: CGFloat = 71
    static let back = CGPoint(x: 92, y: 275)
    static let tv = CGPoint(x: 169, y: 275)
    static let playPause = CGPoint(x: 92, y: 351)
    static let mute = CGPoint(x: 92, y: 426)
    static let volume = CGRect(x: 139, y: 320, width: 61, height: 137)
    static let siri = CGRect(x: 219, y: 119, width: 6, height: 76)
    static let button: CGFloat = 63

    enum Side { case left, right }

    /// The key under a point in drawing coordinates, using each key's real shape.
    static func key(at p: CGPoint) -> RemoteKey? {
        func within(_ c: CGPoint, _ radius: CGFloat) -> Bool { hypot(p.x - c.x, p.y - c.y) <= radius }
        if within(power, powerDiameter / 2 + 2) { return .power }
        let d = hypot(p.x - padCenter.x, p.y - padCenter.y)
        if d <= padInner { return .select }
        if d <= padOuter {
            var angle = atan2(p.y - padCenter.y, p.x - padCenter.x) * 180 / .pi   // 0° right, 90° down
            if angle < -45 { angle += 360 }
            switch angle {
            case -45..<45: return .right
            case 45..<135: return .down
            case 135..<225: return .left
            default: return .up
            }
        }
        for (key, center) in [(RemoteKey.back, back), (.tv, tv), (.playPause, playPause), (.mute, mute)]
            where within(center, button / 2) { return key }
        if volume.contains(p) { return p.y < volume.midY ? .volumeUp : .volumeDown }
        if CGRect(x: siri.minX - 4, y: siri.minY - 6, width: siri.width + 18, height: siri.height + 12).contains(p) { return .siri }
        return nil
    }

    /// Where a callout line ends on the drawing, and which side its label sits on.
    static func anchor(for key: RemoteKey) -> (point: CGPoint, side: Side) {
        let mid = padDotRadius
        let r = button / 2
        switch key {
        case .power: return (CGPoint(x: power.x + powerDiameter / 2, y: power.y), .right)
        case .up: return (CGPoint(x: padCenter.x, y: padCenter.y - mid), .left)
        case .down: return (CGPoint(x: padCenter.x, y: padCenter.y + mid), .left)
        case .left: return (CGPoint(x: padCenter.x - mid, y: padCenter.y), .left)
        // Upper-right part of the right segment, so its line passes above the Siri key instead of over it.
        case .right: return (CGPoint(x: padCenter.x + mid * cos(.pi * 38 / 180), y: padCenter.y - mid * sin(.pi * 38 / 180)), .right)
        case .select: return (CGPoint(x: padCenter.x - 30, y: padCenter.y + 26), .left)
        case .back: return (CGPoint(x: back.x - r, y: back.y), .left)
        case .tv: return (CGPoint(x: tv.x + r, y: tv.y), .right)
        case .playPause: return (CGPoint(x: playPause.x - r, y: playPause.y), .left)
        case .mute: return (CGPoint(x: mute.x - r, y: mute.y), .left)
        case .volumeUp: return (CGPoint(x: volume.maxX, y: volume.minY + 34), .right)
        case .volumeDown: return (CGPoint(x: volume.maxX, y: volume.maxY - 34), .right)
        case .siri: return (CGPoint(x: siri.maxX, y: siri.midY), .right)
        }
    }
}

extension Color {
    static let wandAccent = Color(red: 0.36, green: 0.66, blue: 1.0)
}

/// The Siri Remote exactly as Apple photographs it (mappings are shown by callouts, never on the keys): silver aluminium slab, black clickpad with four dots,
/// large black keys with thin glyphs, silver power key, Siri key on the right edge. Every key is
/// tappable (selects it for editing), reacts to hover and glows while held on the real remote.
struct RemoteView: View {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @Binding var selected: RemoteKey?
    @State private var hovered: RemoteKey?

    private typealias L = RemoteLayout

    var body: some View {
        ZStack {
            floorShadow
            siriButton
            remoteBody
            micSlot
            powerKey
            clickpad
            CircleKey(key: .back, symbol: "chevron.left", center: L.back, diameter: L.button, style: style)
            CircleKey(key: .tv, symbol: "tv", center: L.tv, diameter: L.button, style: style)
            CircleKey(key: .playPause, symbol: "playpause", center: L.playPause, diameter: L.button, style: style)
            CircleKey(key: .mute, symbol: "speaker.slash", center: L.mute, diameter: L.button, style: style)
            volumeRocker
        }
        .frame(width: L.size.width, height: L.size.height)
        // One geometric hit test drives both hover and click, so they always agree.
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture(coordinateSpace: .local).onEnded { value in
            if let key = L.key(at: value.location) { style.select(key) }
        })
        .onContinuousHover(coordinateSpace: .local) { phase in
            let key: RemoteKey?
            if case .active(let point) = phase { key = L.key(at: point) } else { key = nil }
            guard key != hovered else { return }
            hovered = key
            (key == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
        }
    }

    private var style: KeyStyle { KeyStyle(state: state, mappings: mappings, selected: $selected, hovered: hovered) }

    private var floorShadow: some View {
        Ellipse()
            .fill(.black.opacity(0.18))
            .frame(width: 150, height: 22)
            .blur(radius: 14)
            .position(x: L.body.midX, y: L.body.maxY + 4)
    }

    private var remoteBody: some View {
        let shape = RoundedRectangle(cornerRadius: L.bodyCorner, style: .continuous)
        return shape
            // Bead-blasted aluminium: bright left-centre, darker right edge, as in Apple's photo.
            .fill(LinearGradient(stops: [
                .init(color: Color(white: 0.80), location: 0),
                .init(color: Color(white: 0.93), location: 0.08),
                .init(color: Color(white: 0.96), location: 0.35),
                .init(color: Color(white: 0.90), location: 0.75),
                .init(color: Color(white: 0.78), location: 1),
            ], startPoint: .leading, endPoint: .trailing))
            .overlay(shape.fill(LinearGradient(stops: [
                .init(color: .white.opacity(0.25), location: 0),
                .init(color: .clear, location: 0.35),
                .init(color: .black.opacity(0.18), location: 0.75),
                .init(color: .black.opacity(0.30), location: 1),
            ], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.stroke(Color(white: 0.70), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.16), radius: 18, x: 0, y: 10)
            .frame(width: L.body.width, height: L.body.height)
            .position(x: L.body.midX, y: L.body.midY)
    }

    private var micSlot: some View {
        Capsule()
            .fill(Color(white: 0.12))
            .frame(width: 13, height: 4.5)
            .position(L.micSlot)
    }

    private var powerKey: some View {
        PowerKey(style: style)
    }

    private var clickpad: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.13), Color(white: 0.06)],
                                     center: .init(x: 0.45, y: 0.35), startRadius: 10, endRadius: L.padOuter * 1.2))
                .frame(width: L.padOuter * 2, height: L.padOuter * 2)
                .position(L.padCenter)
            PadSegment(key: .right, angle: 0, style: style)
            PadSegment(key: .down, angle: 90, style: style)
            PadSegment(key: .left, angle: 180, style: style)
            PadSegment(key: .up, angle: 270, style: style)
            ClickpadCenter(style: style)
        }
    }

    /// One seamless capsule like the real rocker; each half only adds a soft glow, never an edge.
    private var volumeRocker: some View {
        let selected = selected == .volumeUp || selected == .volumeDown
        return ZStack {
            Capsule().fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
            VStack(spacing: 0) {
                VolumeHalf(key: .volumeUp, symbol: "plus", style: style)
                VolumeHalf(key: .volumeDown, symbol: "minus", style: style)
            }
        }
        .frame(width: L.volume.width, height: L.volume.height)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(selected ? Color.wandAccent : .clear, lineWidth: 2.5).padding(-3))
        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
        .position(x: L.volume.midX, y: L.volume.midY)
    }

    private var siriButton: some View {
        let isPressed = state.pressed.contains(.siri) || state.dictating
        let isSelected = selected == .siri
        return ZStack {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(isPressed ? AnyShapeStyle(Color.wandAccent)
                      : AnyShapeStyle(LinearGradient(colors: [Color(white: 0.93), Color(white: 0.82)],
                                                     startPoint: .leading, endPoint: .trailing)))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(isSelected ? Color.wandAccent : Color(white: 0.72), lineWidth: isSelected ? 2 : 0.6))
                .frame(width: L.siri.width + 2, height: L.siri.height)
                .shadow(color: isPressed ? .wandAccent : .clear, radius: 12)
        }
        .frame(width: 34, height: L.siri.height + 16)
        .contentShape(Rectangle())
        // Half of the key hides behind the body edge, as on the real remote.
        .position(x: L.siri.midX + 3, y: L.siri.midY)
    }
}

/// Shared look: idle, hovered, selected (editing) and pressed (held on the real remote).
struct KeyStyle {
    @ObservedObject var state: AppState
    @ObservedObject var mappings: KeyMappings
    @Binding var selected: RemoteKey?
    var hovered: RemoteKey?

    func isHovered(_ key: RemoteKey) -> Bool { hovered == key }
    func isPressed(_ key: RemoteKey) -> Bool { state.pressed.contains(key.button) }
    func isSelected(_ key: RemoteKey) -> Bool { selected == key }

    /// Black key face; Apple's keys are nearly flat black with a faint sheen.
    func fill(_ key: RemoteKey) -> AnyShapeStyle {
        let hovering = isHovered(key)
        if isPressed(key) {
            return AnyShapeStyle(LinearGradient(colors: [Color.wandAccent, Color(red: 0.22, green: 0.45, blue: 0.95)],
                                                startPoint: .top, endPoint: .bottom))
        }
        let top = isSelected(key) ? 0.26 : (hovering ? 0.2 : 0.13)
        return AnyShapeStyle(LinearGradient(colors: [Color(white: top), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
    }

    func select(_ key: RemoteKey) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = key }
    }
}

private let glyphColor = Color.white.opacity(0.92)

struct CircleKey: View {
    let key: RemoteKey
    let symbol: String
    let center: CGPoint
    let diameter: CGFloat
    let style: KeyStyle

    var body: some View {
        let selected = style.isSelected(key)
        let pressed = style.isPressed(key)
        Circle()
            .fill(style.fill(key))
            .overlay(Circle().stroke(selected ? Color.wandAccent : .clear, lineWidth: 2.5).padding(-3))
            .overlay {
                if symbol == "tv" {
                    TVGlyph(width: diameter * 0.34)
                } else {
                    Image(systemName: symbol).font(.system(size: diameter * 0.33, weight: .light)).foregroundStyle(glyphColor)
                }
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: pressed ? .wandAccent.opacity(0.9) : .black.opacity(0.3), radius: pressed ? 16 : 1.5, y: pressed ? 0 : 1)
            .scaleEffect(pressed ? 0.95 : (style.isHovered(key) ? 1.03 : 1))
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: pressed)
            .animation(.easeOut(duration: 0.15), value: style.isHovered(key))
            .contentShape(Circle())
            .position(center)
    }
}

/// Silver power key with a thin outline, top right.
struct PowerKey: View {
    let style: KeyStyle
    private typealias L = RemoteLayout

    var body: some View {
        let pressed = style.isPressed(.power)
        let selected = style.isSelected(.power)
        Circle()
            .fill(pressed ? AnyShapeStyle(Color.wandAccent)
                  : AnyShapeStyle(LinearGradient(colors: [Color(white: style.isHovered(.power) ? 1 : 0.97), Color(white: 0.86)],
                                                 startPoint: .top, endPoint: .bottom)))
            .overlay(Circle().stroke(selected ? Color.wandAccent : Color(white: 0.35), lineWidth: selected ? 2 : 1))
            .overlay(Image(systemName: "power").font(.system(size: 14, weight: .light))
                .foregroundStyle(pressed ? Color.white : Color(white: 0.2)))
            .frame(width: L.powerDiameter, height: L.powerDiameter)
            .shadow(color: pressed ? .wandAccent : .black.opacity(0.18), radius: pressed ? 10 : 1, y: 0.5)
            .contentShape(Circle())
            .position(L.power)
    }
}

/// The touch surface in the middle of the clickpad (select).
struct ClickpadCenter: View {
    let style: KeyStyle
    private typealias L = RemoteLayout

    var body: some View {
        let pressed = style.isPressed(.select)
        let selected = style.isSelected(.select)
        Circle()
            .fill(pressed ? AnyShapeStyle(Color.wandAccent)
                  : AnyShapeStyle(RadialGradient(colors: [Color(white: style.isHovered(.select) || selected ? 0.17 : 0.11), Color(white: 0.07)],
                                                 center: .init(x: 0.4, y: 0.3), startRadius: 2, endRadius: L.padInner * 1.3)))
            .overlay(Circle().stroke(Color(white: 0.2), lineWidth: 1))
            .overlay(Circle().stroke(selected ? Color.wandAccent : .clear, lineWidth: 2.5))
            .frame(width: L.padInner * 2, height: L.padInner * 2)
            .shadow(color: pressed ? .wandAccent.opacity(0.9) : .clear, radius: 14)
            .contentShape(Circle())
            .position(L.padCenter)
    }
}

/// One quarter of the clickpad ring, centred on `angle` (0° = right, 90° = down). Invisible
/// when idle, like the real seamless ring; lights up on hover, selection or press.
struct PadSegment: View {
    let key: RemoteKey
    let angle: Double
    let style: KeyStyle

    private typealias L = RemoteLayout

    var body: some View {
        let shape = RingSegment(center: L.padCenter, inner: L.padInner, outer: L.padOuter,
                                start: angle - 45, end: angle + 45)
        let radians = angle * .pi / 180
        let dot = CGPoint(x: L.padCenter.x + cos(radians) * L.padDotRadius, y: L.padCenter.y + sin(radians) * L.padDotRadius)
        let pressed = style.isPressed(key)
        let selected = style.isSelected(key)
        ZStack {
            shape.fill(pressed ? Color.wandAccent.opacity(0.85)
                       : (selected ? Color.wandAccent.opacity(0.22) : (style.isHovered(key) ? Color.white.opacity(0.09) : Color.clear)))
            Circle().fill(.white.opacity(0.9)).frame(width: 4, height: 4).position(dot)
        }
        .allowsHitTesting(true)
        .shadow(color: pressed ? .wandAccent.opacity(0.9) : .clear, radius: 14)
        .contentShape(shape)
    }
}

struct VolumeHalf: View {
    let key: RemoteKey
    let symbol: String
    let style: KeyStyle

    private var glow: Color {
        if style.isPressed(key) { return .wandAccent }
        if style.isSelected(key) { return .wandAccent.opacity(0.45) }
        if style.isHovered(key) { return .white.opacity(0.14) }
        return .clear
    }

    var body: some View {
        ZStack {
            RadialGradient(colors: [glow, glow.opacity(0)], center: .center, startRadius: 0, endRadius: 46)
            Image(systemName: symbol).font(.system(size: 21, weight: .light)).foregroundStyle(glyphColor)
        }
        .shadow(color: style.isPressed(key) ? .wandAccent.opacity(0.9) : .clear, radius: 12)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: style.isHovered(key))
    }
}

/// The TV / Control Center glyph as printed on the remote: a thin screen outline with a short stand.
struct TVGlyph: View {
    let width: CGFloat
    var body: some View {
        VStack(spacing: width * 0.12) {
            RoundedRectangle(cornerRadius: width * 0.1, style: .continuous)
                .stroke(glyphColor, lineWidth: 1.4)
                .frame(width: width, height: width * 0.68)
            Capsule().fill(glyphColor).frame(width: width * 0.45, height: 1.4)
        }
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
