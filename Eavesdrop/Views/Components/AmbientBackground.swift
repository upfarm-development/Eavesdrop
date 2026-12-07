import SwiftUI

/// A slow, low-contrast mesh behind the content. Liquid Glass needs something with
/// colour and movement underneath it, otherwise the material reads as flat grey.
struct AmbientBackground: View {
    var tint: Color = .appAccent
    /// Artwork to take the colour from, when there is any.
    var artwork: URL? = nil
    /// The Soft Tint wash: a colour at the top of the screen, fading to the warm
    /// base rather than filling it. Nil for every screen not yet moved to Soft
    /// Tint — those keep the mesh or the artwork wash below, unchanged.
    var softTint: Color? = nil

    /// Static by design. This sits behind scrolling grids, and a mesh gradient
    /// animating forever means a full-screen shader recomposite every frame —
    /// which is most of what made a large library feel choppy on device.
    private let phase: Double = 0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appSettings) private var settings
    private var isPlain: Bool { settings?.plainBackgrounds ?? false }
    private var isTrueBlack: Bool { settings?.trueBlackDark ?? false }

    /// The flat colour a plain background uses.
    static let plainColour = Color(UIColor { traits in
        // Light is the cool ground, not the system's white.
        traits.userInterfaceStyle == .dark
            ? .systemBackground
            : UIColor(Metrics.softTintBase)
    })

    var body: some View {
        if isPlain {
            plain
        } else if let softTint {
            softTintWash(softTint)
        } else if let artwork {
            artworkBackdrop(artwork)
        } else {
            mesh
        }
    }

    /// A colour at the top, fading to the warm base by about 45% of the way down — never a
    /// full-bleed fill.
    private func softTintWash(_ tint: Color) -> some View {
        let base = colorScheme == .dark ? Color.black : Metrics.softTintBase
        // Light draws the tint at its own strength.
        let top = colorScheme == .dark ? tint.opacity(0.5) : tint
        return ZStack {
            base.ignoresSafeArea()
            LinearGradient(
                // Fading to the same colour at zero, not to `.clear`, so the
                // ramp cannot pick up a grey midpoint on the way down.
                colors: [top, top.opacity(0)],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.45)
            )
            .ignoresSafeArea()
        }
    }

    /// No mesh, no wash. The system's own background, which is white in light and
    /// either near-black or true black in dark.
    private var plain: some View {
        Self.plainColour.ignoresSafeArea()
    }

    /// The same treatment the player gives episode art: scaled past the edges,
    /// blurred until only the colour is left, and shaded so text stays legible.
    private func artworkBackdrop(_ url: URL) -> some View {
        Color(colorScheme == .dark ? .black : .white)
            .overlay {
                ArtworkView(url: url, cornerRadius: 0)
                    .scaleEffect(1.6)
                    .blur(radius: 70, opaque: true)
                    // Held well back, and desaturated rather than boosted.
                    .opacity(colorScheme == .dark ? 0.64 : 0.51)
                    // Held at 1: the cover's own saturation, neither pushed nor pulled.
                    .saturation(1.0)
            }
            .overlay {
                Rectangle()
                    .fill(colorScheme == .dark
                          ? .black.opacity(isTrueBlack ? 0.62 : 0.41)
                          : .white.opacity(0.45))
            }
            .clipped()
            .ignoresSafeArea()
    }

    private var mesh: some View {
        // Painted on an opaque base, like the artwork wash above it.
        Self.plainColour
            .overlay {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: points,
                    colors: colors
                )
            }
            .overlay {
                // Keeps text legible over the brighter corners of the mesh.
                Rectangle()
                    .fill(colorScheme == .dark
                          ? .black.opacity(isTrueBlack ? 0.58 : 0.35)
                          : .white.opacity(0.45))
            }
            .ignoresSafeArea()
    }

    private var points: [SIMD2<Float>] {
        let drift = Float(phase) * 0.12
        return [
            SIMD2(0.0, 0.0), SIMD2(0.5, 0.0), SIMD2(1.0, 0.0),
            SIMD2(0.0, 0.5), SIMD2(0.5 + drift, 0.5 - drift), SIMD2(1.0, 0.5),
            SIMD2(0.0, 1.0), SIMD2(0.5 - drift, 1.0), SIMD2(1.0, 1.0)
        ]
    }

    private var colors: [Color] {
        let base = colorScheme == .dark ? Color.black : Color(white: 0.97)
        return [
            tint.opacity(colorScheme == .dark ? 0.45 : 0.30), base, tint.opacity(colorScheme == .dark ? 0.28 : 0.18),
            base, tint.opacity(colorScheme == .dark ? 0.20 : 0.12), base,
            tint.opacity(colorScheme == .dark ? 0.30 : 0.20), base, tint.opacity(colorScheme == .dark ? 0.40 : 0.26)
        ]
    }
}
