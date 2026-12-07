import SwiftUI
import UIKit

/// Holds the app behind the logo for the moment it takes to warm the first screenful of covers, so
/// the library is never seen half-drawn.
@MainActor
@Observable
final class LaunchGate {
    static let shared = LaunchGate()

    /// Longest the logo may ever be shown, however slow the disk is.
    static let timeout: Duration = .milliseconds(1200)

    private(set) var isCovering = true

    private init() {}

    func lower() {
        guard isCovering else { return }
        withAnimation(.easeOut(duration: 0.28)) { isCovering = false }
    }
}

struct LaunchCover: View {
    /// Read once, when the cover is made. The icon cannot change while this is on
    /// screen — changing it needs the settings screen, which is behind this — so
    /// there is nothing to observe.
    private let icon = AppIconGroup.current()

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            // The chosen icon's own ground rather than the system background, so this reads as the
            // app arriving instead of a blank screen with a logo.
            LinearGradient(
                colors: [ground, groundEdge],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                Image(icon.preview(dark: isDark))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 104, height: 104)
                    .clipShape(.rect(cornerRadius: 24))
                    .shadow(color: .black.opacity(isLightGround ? 0.22 : 0.45), radius: 22, y: 10)

                Text("Eavesdrop")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(wordmark)
            }
        }
        // Above everything, and untouchable — the point is that nothing half-built
        // is reachable, not that there is something to interact with.
        .transition(.opacity)
        .allowsHitTesting(false)
    }

    private var isLightGround: Bool { icon.isLightGround(dark: isDark) }

    private var ground: Color { Color(hex: icon.ground(dark: isDark)) }

    /// The bottom of the gradient: the same colour, moved away from the top.
    private var groundEdge: Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(ground).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let shifted = isLightGround ? brightness - 0.07 : brightness + 0.07
        return Color(UIColor(
            hue: hue,
            saturation: saturation,
            brightness: min(max(shifted, 0), 1),
            alpha: 1
        ))
    }

    /// White on the dark grounds, near-black on the pale ones. Computed from the
    /// ground rather than from which drawing it is, so it stays right whatever the
    /// artwork does.
    private var wordmark: Color {
        isLightGround ? .black.opacity(0.78) : .white.opacity(0.92)
    }
}
