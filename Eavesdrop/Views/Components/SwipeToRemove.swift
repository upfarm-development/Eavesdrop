import SwiftUI
import UIKit

/// Swipe a row leftwards to reveal a single destructive action.
@MainActor
private final class DragSession {
    /// `true` this row, `false` the scroll view, `nil` not yet decided.
    var isTracking: Bool?
}

struct SwipeToRemove<Content: View>: View {
    var title: String
    var symbol: String
    /// Rows with nothing to remove don't swipe at all.
    var isEnabled: Bool = true
    /// Red for anything that leaves the library, the accent colour for anything
    /// that only leaves a list — the same rule the queue screens follow.
    var tint: Color = .red
    var action: () -> Void
    /// What tapping the row does — opening the episode, usually.
    var onTap: (() -> Void)? = nil
    /// Whether committing carries the row the rest of the way off the screen before `action` runs.
    var exitsOnCommit: Bool = false

    /// Whether a finger is currently down on the row, for the press feedback.
    @State private var isTouched = false

    private var showsPress: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    @ViewBuilder var content: Content

    @State private var offset: CGFloat = 0
    @State private var isOpen = false
    /// The row's width, so a committed swipe knows how far "off the screen" is.
    @State private var rowWidth: CGFloat = 0
    /// Set while the row is on its way out, so the red block leaves with it
    /// rather than being left behind as an empty bar.
    @State private var isLeaving = false

    /// Who owns the drag in progress, held outside SwiftUI's state.
    @State private var session = DragSession()

    private let restWidth: CGFloat = 92
    private let commitWidth: CGFloat = 190

    /// How far a finger travels before this gesture engages at all.
    private let engageDistance: CGFloat = 40

    var body: some View {
        rowContent
            .simultaneousGesture(isEnabled ? swipe : nil)
    }

    private var rowContent: some View {
        ZStack(alignment: .trailing) {
            if offset < -1 {
                button
                    // Past the commit point the button claims the whole row, so
                    // it's obvious that letting go now will delete.
                    .frame(width: max(restWidth, -offset))
                    // Slid in from under the trailing edge rather than faded in at
                    // full size: it should read as pulling a drawer out from the
                    // side you're swiping from, so it tracks the finger exactly.
                    .offset(x: max(0, restWidth + offset))
                    .opacity(isLeaving ? 0 : 1)
                    .transition(.identity)
            }

            tappableContent
                // A row opened from here is a tap like any other, and had no feedback at all:
                // playlists, which are opened this way, answered a finger with nothing until the
                // next screen arrived.
                .scaleEffect(showsPress && isTouched && !isOpen ? 0.975 : 1)
                .opacity(showsPress && isTouched && !isOpen ? 0.85 : 1)
                // Instant down, quick back: the row is often opening a page, and
                // the page should not arrive on top of an animation still
                // settling.
                .animation(isTouched ? nil : .snappy(duration: 0.14), value: isTouched)
                .onLongPressGesture(minimumDuration: 0, pressing: { isTouched = $0 }, perform: {})
                .offset(x: offset)
        }
        // Tight only while the button is out from under the edge.
        .clipShape(Rectangle().inset(by: offset < -1 ? 0 : -80))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
    }

    /// While the button is parked open, a tap anywhere on the row puts it away rather than reaching
    /// the content.
    private var tappableContent: some View {
        content
            .background(Color.clear)
            .contentShape(.rect)
            .gesture(
                TapGesture().onEnded { if isOpen { close() } else { onTap?() } },
                including: tapMask
            )
    }

    private var tapMask: GestureMask {
        // Open, this tap wins outright — "a tap anywhere puts it away" is the
        // whole point, and the content's own taps are beside it.
        if isOpen { return .gesture }
        // Closed, `.all` is what `.onTapGesture` already meant, so a caller with an `onTap` keeps
        // today's precedence and inner buttons keep working.
        return onTap == nil ? .subviews : .all
    }

    /// A full-bleed block, not the system's inset capsule.
    private var button: some View {
        Button {
            commit()
        } label: {
            ZStack(alignment: .trailing) {
                tint

                // Fixed width, pinned to the trailing edge, so only the colour grows as the row is
                // dragged.
                VStack(spacing: 4) {
                    Image(systemName: symbol)
                        .font(.title3)
                    Text(title)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(width: restWidth)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: engageDistance)
            .onChanged { value in
                if session.isTracking == nil {
                    // Decided once, from the shape of the first real movement.
                    // Re-deciding every frame would let a scroll that drifts
                    // sideways halfway down the page suddenly drag the row.
                    let claimed = abs(value.translation.width) > abs(value.translation.height)
                    session.isTracking = claimed
                }
                // Vertical intent belongs to the scroll view.
                guard session.isTracking == true else { return }
                let base = isOpen ? -restWidth : 0
                let proposed = base + value.translation.width
                // Rubber-band the wrong way rather than letting the row slide right.
                offset = proposed > 0 ? proposed / 5 : proposed
            }
            .onEnded { _ in
                let wasTracking = session.isTracking == true
                session.isTracking = nil

                // The scroll view's drag: nothing here ever moved, so there is
                // nothing to settle back.
                guard wasTracking else { return }

                if offset <= -commitWidth {
                    commit()
                } else if offset <= -restWidth / 2 {
                    withAnimation(.snappy(duration: 0.22)) {
                        offset = -restWidth
                        isOpen = true
                    }
                } else {
                    close()
                }
            }
    }

    private func commit() {
        guard exitsOnCommit, rowWidth > 0 else {
            withAnimation(.snappy(duration: 0.2)) {
                offset = 0
                isOpen = false
            }
            action()
            return
        }

        // Carried out, not put back.
        withAnimation(.easeIn(duration: 0.18)) {
            offset = -(rowWidth + 24)
            isOpen = false
            isLeaving = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            action()

            // Still here after the list has had its say: the action did not take the row away (a
            // download deleted from an episode that stays on the shelf), so it has to come back.
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(.snappy(duration: 0.25)) {
                offset = 0
                isLeaving = false
            }
        }
    }

    private func close() {
        withAnimation(.snappy(duration: 0.22)) {
            offset = 0
            isOpen = false
        }
    }
}
