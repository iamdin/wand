import SwiftUI

/// Liquid Glass on macOS 26, frosted material before that.
extension View {
    @ViewBuilder
    func wandGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 1))
        }
    }

    /// Frosted card for the floating panels. Drawn as an ordinary SwiftUI shape (material, tint,
    /// highlight) rather than a glass effect, because the glass effect does not animate its size:
    /// it jumps to the new height after the animation, which made expanding and collapsing stutter.
    func wandCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return self.padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(.regularMaterial)
                    .overlay(shape.fill(Color.white.opacity(0.55)))
                    .overlay(shape.stroke(Color.white, lineWidth: 1))
                    .overlay(shape.stroke(Color.black.opacity(0.06), lineWidth: 0.5).padding(-0.5))
                    .shadow(color: .black.opacity(0.10), radius: 20, y: 10)
            }
            .clipShape(shape)
    }

    /// Standard macOS push buttons inside the cards: glass buttons read as disabled on the light window.
    @ViewBuilder
    func wandButtonStyle(prominent: Bool = false) -> some View {
        if prominent {
            self.buttonStyle(.borderedProminent).tint(.wandAccent)
        } else {
            self.buttonStyle(.bordered)
        }
    }
}

/// Groups glass shapes so they blend into each other on macOS 26.
struct WandGlassGroup<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder let content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}
