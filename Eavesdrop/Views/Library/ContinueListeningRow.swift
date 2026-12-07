import SwiftData
import SwiftUI

/// The Continue Listening carousel at the top of Home.
struct ContinueListeningRow: View {
    /// How to leave the row for a show's own page.
    var openPodcast: (Podcast) -> Void

    @Environment(\.modelContext) private var context
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerEngine.self) private var player

    /// Kept in a store rather than in this view's own state.
    @State private var scrollPosition: String?
    /// Set when a card is played, because the entries that follow may take a
    /// moment to arrive and the rewind has to survive until they do.
    @Environment(\.colorScheme) private var colorScheme
    @State private var rewindPending = false

    private var store: ContinueListeningStore { .shared }
    private var entries: [ContinueListeningEntry] { store.entries }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !entries.isEmpty {
                HStack(spacing: 6) {
                    Text("Continue Listening")
                        .font(.system(size: 17, weight: .bold))
                    Spacer()
                    Text("\(entries.count)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) {
                        ForEach(entries) { entry in
                            card(entry)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $scrollPosition)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                // The row is inset from the page gutter like everything else, but
                // its contents must be able to run to both edges as they scroll.
                .scrollClipDisabled()
            }
        }
        .task(id: derivationKey) {
            // Let the burst settle first.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            store.refresh(key: derivationKey, in: context)
        }
        // Playing a card usually removes it — it becomes the episode in progress, or leaves the row
        // entirely — and the cards after it shuffle left.
        .onChange(of: entries.map(\.id)) {
            guard rewindPending else { return }
            rewindPending = false
            withAnimation(.snappy(duration: 0.25)) { scrollPosition = entries.first?.id }
        }
        // Back to the front on the way in.
        .onAppear { scrollPosition = entries.first?.id }
        // And when something new takes the front, wherever it was started from.
        .onChange(of: entries.first?.id) { _, _ in
            withAnimation(.snappy(duration: 0.25)) { scrollPosition = entries.first?.id }
        }
    }

    /// Everything the row depends on that is cheap to read. Deliberately not the
    /// episodes themselves — finding those is the work this key exists to avoid
    /// repeating.
    private var derivationKey: String {
        [
            String(LibraryMetrics.shared.generation),
            player.currentEpisode?.id ?? "-",
            String(player.isPlaying)
        ].joined(separator: "|")
    }

    private func card(_ entry: ContinueListeningEntry) -> some View {
        Button {
            player.playFollowingShelf(entry.episode)
            // Rewound twice on purpose: now, so the row moves with the tap, and
            // again when the entries change, because the card that is first now
            // may not be the card that is first afterwards.
            rewindPending = true
            withAnimation(.snappy(duration: 0.25)) { scrollPosition = entries.first?.id }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    ArtworkView(
                        episode: entry.episode,
                        cornerRadius: 12,
                        maxPixelSize: ArtworkCache.rowPixels
                    )
                    .frame(width: 56, height: 56)

                    // The episode title alone, over two lines.
                    Text(entry.episode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                        // A frame rather than a trailing Spacer.
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // Purely a cue that the card plays — the whole card is
                    // already the button, so this carries no gesture of its own.
                    Circle()
                        .fill(Metrics.filledControl(colorScheme))
                        .frame(width: 40, height: 40)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Metrics.filledControlGlyph(colorScheme))
                                .offset(x: 1)
                        }
                }

                // Kept, so the progress bars line up across cards whether a title
                // runs to one line or two — but with the card shorter there is
                // little left for it to absorb.
                Spacer(minLength: 0)

                // The two states read differently on purpose: one is picking up
                // where you left off, the other is starting something.
                switch entry.kind {
                case .resume:
                    // Bar and time on one line rather than stacked.
                    HStack(spacing: 8) {
                        // The time left is written beside it.
                        ProgressView(value: entry.episode.progressFraction)
                            .accessibilityHidden(true)
                            .tint(Color.appAccent)

                        Text(entry.episode.remainingText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .fixedSize()
                    }
                case .newEpisode:
                    HStack(spacing: 6) {
                        Text("New")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.appAccent, in: .capsule)
                        Text(entry.episode.publishedText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(12)
            // 300 wide, per the mockup — wide enough that a second card is always partly visible,
            // which is what tells you the row scrolls.
            .frame(width: 300, height: 112, alignment: .topLeading)
            .softTintCard()
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button("Play Now", systemImage: "play.fill") { player.playFollowingShelf(entry.episode) }
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.enqueue(entry.episode, next: true) }
            Divider()

            // The card names the show but was a dead end to it: the only way from
            // here to the show's page was to find it again in the library below.
            Button("Go to Podcast", systemImage: "square.stack") {
                openPodcast(entry.podcast)
            }
            Divider()
            Button("Mark as Played", systemImage: "checkmark.circle") {
                library.setPlayed(entry.episode, true)
            }

            // The row had no way to say "not this one".
            Button("Remove from Continue Listening", systemImage: "rectangle.badge.minus", role: .destructive) {
                library.dismissFromContinueListening(entry.podcast)
                store.invalidate()
            }
        }
    }
}
