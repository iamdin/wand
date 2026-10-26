import SwiftUI

/// Tiny four-point stars that give the remote its "wand" feel. All light comes from the tip and only
/// on input: a burst when a key is pressed and a stream of stardust while dictating. Idle is dark.
/// Positions are in drawing coordinates (RemoteLayout), so they follow the remote's scale.
final class SparkleSystem {
    struct Sparkle {
        var position: CGPoint
        var velocity: CGVector
        let born: Double
        let life: Double
        let size: CGFloat
        let color: Color
        let spin: Double
    }

    /// The chosen colours: blue, violet, gold, pink, with white as an accent.
    static let palette: [Color] = [.wandAccent, Color(red: 0.62, green: 0.42, blue: 1.0),
                                   Color(red: 1.0, green: 0.70, blue: 0.18), Color(red: 1.0, green: 0.42, blue: 0.72), .white]
    static func randomColor() -> Color { palette.randomElement()! }

    /// Stars start along a short band at the tip, then all rise upward.
    static func randomStart() -> CGPoint {
        CGPoint(x: tip.x + .random(in: -45...45), y: tip.y + .random(in: -6...6))
    }

    /// Bottom-to-top: mostly straight up, a little sideways sway.
    static func upwardVelocity() -> CGVector {
        CGVector(dx: .random(in: -12...12), dy: -.random(in: 45...95))
    }

    /// Where stars appear: a little above the remote's top edge, like light leaving a wand's tip.
    static let tip = CGPoint(x: RemoteLayout.body.midX, y: RemoteLayout.body.minY - 24)

    private(set) var sparkles: [Sparkle] = []
    private var lastUpdate: Double?
    private var streamDebt: Double = 0

    /// Stars are still in flight.
    func isActive(now: Double) -> Bool { !sparkles.isEmpty }

    func burst(now: Double, count: Int = 10) {
        for _ in 0..<count {
            sparkles.append(Sparkle(position: Self.randomStart(), velocity: Self.upwardVelocity(),
                                    born: now + .random(in: 0...0.35),  // staggered, so they pop up one by one
                                    life: .random(in: 0.8...1.6), size: .random(in: 5...13),
                                    color: Self.randomColor(), spin: .random(in: -3...3)))
        }
    }

    /// Advances the simulation to `now`. `streaming` emits stardust from the tip.
    func update(now: Double, streaming: Bool) {
        let dt = min(0.1, now - (lastUpdate ?? now))
        lastUpdate = now
        if streaming {
            streamDebt += dt * 12
            while streamDebt >= 1 {
                streamDebt -= 1
                sparkles.append(Sparkle(position: Self.randomStart(), velocity: Self.upwardVelocity(),
                                        born: now, life: .random(in: 0.9...1.8), size: .random(in: 5...12),
                                        color: Self.randomColor(), spin: .random(in: -2...2)))
            }
        }
        for i in sparkles.indices where now >= sparkles[i].born {
            sparkles[i].position.x += sparkles[i].velocity.dx * dt
            sparkles[i].position.y += sparkles[i].velocity.dy * dt
            sparkles[i].velocity.dx *= 1 - 1.1 * dt
            sparkles[i].velocity.dy = sparkles[i].velocity.dy * (1 - 1.1 * dt) - 8 * dt
        }
        sparkles.removeAll { now - $0.born > $0.life }
    }

    static func star(at center: CGPoint, radius: CGFloat, rotation: Double) -> Path {
        var path = Path()
        for i in 0..<8 {
            let angle = rotation + Double(i) * .pi / 4 - .pi / 2
            let r = i.isMultiple(of: 2) ? radius : radius * 0.26
            let p = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
            i == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }
}

/// Draws the sparkles; `scale` / `origin` map drawing coordinates into the stage.
struct SparkleCanvas: View {
    let system: SparkleSystem
    let now: Double
    let streaming: Bool
    let scale: CGFloat
    let origin: CGPoint

    var body: some View {
        Canvas { context, _ in
            system.update(now: now, streaming: streaming)
            for s in system.sparkles where now >= s.born {
                let t = (now - s.born) / s.life
                let alpha = sin(.pi * min(1, max(0, t)))
                let p = CGPoint(x: origin.x + s.position.x * scale, y: origin.y + s.position.y * scale)
                let r = s.size * scale * (0.6 + 0.4 * sin(.pi * t))
                let star = SparkleSystem.star(at: p, radius: r, rotation: s.spin * (now - s.born))
                var glow = context
                glow.addFilter(.blur(radius: r * 0.8))
                glow.fill(star, with: .color(s.color.opacity(alpha * 0.6)))
                context.fill(star, with: .color(s.color.opacity(alpha)))
            }
        }
        .allowsHitTesting(false)
    }
}
