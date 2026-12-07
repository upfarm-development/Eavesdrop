import SwiftUI

/// A page opened *beside* a list rather than over it, on a window wide enough to hold both.
struct SidePanelLayout<Content: View, Panel: View>: View {
    var isOpen: Bool
    /// Width the player's own panel is taking out of the window, divider
    /// included. Zero when the player is not holding a column.
    var reservedWidth: CGFloat = 0
    @ViewBuilder var content: Content
    @ViewBuilder var panel: Panel

    @Environment(\.windowSize) private var windowSize

    var body: some View {
        HStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity)
                // Pinned to its final width the instant the panel opens, and that change is
                // deliberately not animated.
                .frame(width: isOpen ? paneWidth : nil)
                .animation(nil, value: paneWidth)

            if isOpen {
                // A rule of exactly one point, because `paneWidth` subtracts one.
                // A `Divider`'s own width is a system detail this cannot assume.
                Rectangle()
                    .fill(.separator)
                    .frame(width: 1)
                    .ignoresSafeArea()

                panel
                    .frame(width: SidePanelMetrics.width(in: windowSize))
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.28), value: isOpen)
    }

    private var paneWidth: CGFloat {
        max(0, windowSize.width - reservedWidth - SidePanelMetrics.width(in: windowSize) - 1)
    }
}

enum SidePanelMetrics {
    /// Wide enough for a show's episode rows without starving the list beside it.
    /// The landscape figure is the larger one for the same reason the player's is:
    /// there is more to spare, and the rows read better with it.
    static func width(in windowSize: CGSize) -> CGFloat {
        windowSize.width > windowSize.height ? 420 : 380
    }

    /// Below this a panel and a list cannot both be useful, so everything pushes the way the phone
    /// navigates.
    static func fits(_ windowSize: CGSize) -> Bool { windowSize.width > 700 }
}

extension View {
    /// Dismisses a side panel when the list beside it is tapped somewhere that is not a row or a
    /// tile.
    @ViewBuilder
    func dismissesPanel(when isOpen: Bool, _ dismiss: @escaping () -> Void) -> some View {
        background {
            if isOpen {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture(perform: dismiss)
            }
        }
    }
}
