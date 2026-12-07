import SwiftUI
import UIKit

/// A tile that answers when it is touched.
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    /// How the release plays. Quick, because whatever this is attached to either
    /// starts playing or opens a page, and neither leaves time for a spring.
    var release: Animation = .snappy(duration: 0.14)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            // Instant on the way down, and quick on the way back.
            .animation(configuration.isPressed ? nil : release, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    /// For artwork that opens a page: quick, because the page follows it.
    static var pressable: PressableButtonStyle { PressableButtonStyle() }

    /// For rows, where a scale that reads well on a square looks like a wobble
    /// across the full width of the screen.
    static var pressableRow: PressableButtonStyle { PressableButtonStyle(scale: 0.975) }
}


extension View {
    /// Press feedback where the tapped thing survives the tap.
    @ViewBuilder
    func pressableWhereItShows(row: Bool = false) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            buttonStyle(row ? .pressableRow : .pressable)
        } else {
            buttonStyle(.plain)
        }
    }
}
