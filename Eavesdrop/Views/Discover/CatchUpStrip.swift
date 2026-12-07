import SwiftData
import SwiftUI

/// One card: the cover, fading into a colour taken from it, with the reason to
/// go back underneath.
struct CatchUpCard: View {
    var card: CatchUpPicker.Card
    var width: CGFloat
    var height: CGFloat
    var onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    /// The colour the card sits on, once it is known.
    private var ground: Color? {
        ArtworkColour.shared.colour(for: card.artworkURL)
    }

    /// What it sits on meanwhile: the page's own surface, so nothing flashes.
    private var restingGround: Color {
        ground ?? Color(.secondarySystemBackground)
    }

    var body: some View {
        Button(action: onOpen) { cardBody }
        .pressableWhereItShows()
        // Worked out here rather than while the body is being built.
        .task(id: card.artworkURL) { await ArtworkColour.shared.prepare(card.artworkURL) }
        // It arrives after the image does, so it fades in rather than snapping.
        .animation(.easeOut(duration: 0.45), value: ground)
    }

    /// How tall the words turned out to be, so the wash behind them can be sized
    /// to them rather than to the card.
    @State private var textHeight: CGFloat = 120

    /// A landscape card, the picture filling it and the words over the foot of it.
    private var cardBody: some View {
        ZStack(alignment: .bottomLeading) {
            restingGround

            ArtworkView(url: card.artworkURL, cornerRadius: 0)
                .frame(width: width, height: height)
                .clipped()

            // Only over the bottom third, and reaching the card's own colour
            // rather than plain black, so the type sits on the picture instead
            // of on a bar laid across it.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: restingGround.opacity(0.75), location: 0.55),
                    .init(color: restingGround, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Sized from the words rather than from the card. It was half the
            // card's width, which on an iPad is half of something much wider and
            // put a huge wash over a picture the type only sits at the foot of.
            .frame(height: min(height, textHeight * 1.7))
            .frame(maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)

            text
        }
        .frame(width: width, height: height)
        .clipShape(.rect(cornerRadius: 22))
        .contentShape(.rect)
    }

    /// Sits on the floor of the card, and every card's words start at the same height as the one
    /// before.
    private var text: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(card.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))

            Text(card.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)

            // Always drawn, empty or not, and always reserving its three lines.
            Text(card.summary)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(3, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .frame(width: width, alignment: .bottomLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
        // The ground is chosen to be quiet, but a pale cover can still average
        // pale; this keeps white text legible whatever it lands on.
        .background {
            LinearGradient(
                colors: [.clear, .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        }
    }
}


/// The same cards, smaller, sitting at the top of a page rather than filling the screen.
struct CatchUpStrip: View {
    var onOpen: (CatchUpPicker.Card) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var cards: [CatchUpPicker.Card] = []
    /// Which slot of the repeated run is centred, rather than which card: the
    /// same card appears in several slots.
    @State private var current: Int?
    @State private var advances = true

    /// How many times the three cards are laid out end to end.
    private static let copies = 9

    /// Repeated only when there is more than one thing to repeat. A single card
    /// laid out nine times is the same podcast nine times, which is what it
    /// looked like once two of the three had been taken.
    private var loop: [Int] {
        guard cards.count > 1 else { return cards.isEmpty ? [] : [0] }
        return Array(0..<(cards.count * Self.copies))
    }

    private func card(at slot: Int) -> CatchUpPicker.Card {
        cards[slot % cards.count]
    }

    /// The slot to start on and to come back to: the middle run, so there is as
    /// much to scroll through in each direction.
    private var middle: Int {
        guard !cards.isEmpty else { return 0 }
        return (Self.copies / 2) * cards.count
    }

    /// Fixed at the brief's own size — a landscape card rather than the square
    /// one this used to be — with just enough either side for the neighbours
    /// to show, which is what tells you the row scrolls.
    private var cardWidth: CGFloat { 300 }
    private var cardHeight: CGFloat { 210 }

    /// How much of the cards either side is visible.
    private var peek: CGFloat { 34 }

    var body: some View {
        Group {
            if cards.isEmpty {
                // Not `EmptyView`: a Group that resolves to one is treated as no
                // view at all, so the task that loads the cards never runs and it
                // stays empty for ever. Something with no height, instead.
                Color.clear.frame(height: 0)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Catch Up")
                        .font(.headline)
                        .padding(.horizontal, Metrics.gutter)

                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 10) {
                            ForEach(loop, id: \.self) { slot in
                                CatchUpCard(card: card(at: slot), width: cardWidth, height: cardHeight) {
                                    onOpen(card(at: slot))
                                }
                                .id(slot)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    // Aligned to the cards rather than to the page, which is what
                    // lets one sit centred with its neighbours showing.
                    .scrollTargetBehavior(.viewAligned)
                    .scrollIndicators(.hidden)
                    .scrollPosition(id: $current)
                    .safeAreaPadding(.horizontal, peek + 5)
                    .frame(height: cardHeight)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8).onChanged { _ in advances = false }
                    )
                    .task(id: "\(advances)-\(cards.count)") { await runAdvancing() }
                    // Hand-scrolling only. The auto-advance re-centres itself
                    // before it steps, and reacting here as well would write to
                    // the value its animation is driving.
                    .onChange(of: current) { _, slot in
                        guard !advances, let slot else { return }
                        recentreIfNeeded(from: slot)
                    }

                    // So it reads as three rather than as one that changes.
                    HStack(spacing: 6) {
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, _ in
                            Capsule()
                                .fill(.primary.opacity(index == centredIndex ? 0.8 : 0.22))
                                .frame(width: index == centredIndex ? 18 : 6, height: 5)
                        }
                    }
                    .animation(.snappy(duration: 0.3), value: current)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        // Loaded on the way in, and again on the way back from a show — which is where this went
        // wrong: reloading reset the carousel to the first card, so coming back from the third one
        // landed on the first.
        .task {
            let fresh = CatchUpPicker.cards(in: context)
            let isSameHand = fresh.map(\.id) == cards.map(\.id)
            cards = fresh
            if !isSameHand || current == nil {
                current = middle
            }
        }
    }

    /// Which of the three is centred, whichever copy of it is on screen.
    private var centredIndex: Int {
        guard let current, !cards.isEmpty else { return 0 }
        return current % cards.count
    }

    /// Moves back to the middle run when an edge is near, before anything is animated and without
    /// animating the move itself.
    @discardableResult
    private func recentreIfNeeded(from slot: Int) -> Int {
        let run = cards.count
        guard run > 1, slot < run || slot + 1 >= loop.count - run else { return slot }
        let centred = middle + (slot % run)
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { current = centred }
        return centred
    }

    private func runAdvancing() async {
        guard advances, !reduceMotion, cards.count > 1 else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(9))
            guard !Task.isCancelled, advances, let slot = current else { return }

            // Correct first, while nothing is moving, then animate from wherever
            // that left it.
            let from = recentreIfNeeded(from: slot)
            if from != slot {
                // The scroll view is still settling on the silent jump. Starting
                // the slide into that lands it from the wrong place.
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, advances else { return }
            }

            // A curve, not a spring.
            withAnimation(.easeInOut(duration: 0.45)) { current = from + 1 }
        }
    }
}
