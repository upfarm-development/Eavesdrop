import SwiftData
import SwiftUI

/// The play queue.
struct UpNextView: View {
    /// Bumped when the tab you are already on is tapped again: put whatever is
    /// open away and go back to the list.
    var closePanelRequests: Int = 0

    @Environment(PlayerEngine.self) private var player

    @State private var selected: Episode?
    /// Cosmetic only: reorder and swipe-to-remove already work without it —
    /// see the note on `list` below. This just makes the drag handles read as
    /// more deliberate while it's on, and gives "Clear" a slot to appear in.
    @State private var isEditing = false

    private var queue: [Episode] { player.upNext }

    var body: some View {
        NavigationStack {
            Group {
                if queue.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        header
                        EmptyStateView(
                            symbol: "text.line.first.and.arrowtriangle.forward",
                            title: "Nothing queued",
                            message: "Add episodes with Play Next or Play Last and they'll line up here."
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, Metrics.gutter)
                } else {
                    list
                }
            }
            .background { AmbientBackground(softTint: Color(hex: 0xefe3d0)) }
            .interactivePopEnabled()
            // The tick this screen has been declaring and never reading: tapping
            // Up Next while already on it puts whatever is open away.
            .onChange(of: closePanelRequests) { selected = nil }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selected) { EpisodeDetailView(episode: $0) }
        }
    }

    private var header: some View {
        PageHeader(title: "Up Next") {
            // `.borderless` on both, and it is load-bearing: a button in a List row otherwise takes
            // the whole row as its hit area, so two of them in one row means a tap on Done can fire
            // Clear.
            HStack(spacing: 0) {
            if isEditing {
                Button {
                    for episode in queue { player.removeFromQueue(episode) }
                } label: {
                    Text("Clear")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(queue.isEmpty)
                .padding(.trailing, 6)
            }

            Button {
                isEditing.toggle()
            } label: {
                Text(isEditing ? "Done" : "Edit")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.appAccent)
                    .frame(height: 40)
                    .padding(.horizontal, 16)
                    .softTintCard(opacity: 0.55, radius: 20)
                    // Drawn at the mockup's 40, tapped at the 44 the audit
                    // asks for. The extra two points each way are invisible.
                    .padding(.vertical, 2)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private var playingCard: some View {
        if let episode = player.currentEpisode {
            VStack(alignment: .leading, spacing: 10) {
                Text("PLAYING")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    ArtworkView(episode: episode, cornerRadius: 12, maxPixelSize: ArtworkCache.rowPixels)
                        .frame(width: 52, height: 52)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(episode.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 8) {
                            // The time left is written beside it.
                            ProgressView(value: player.progressFraction)
                                .tint(Color.appAccent)
                                .accessibilityHidden(true)
                            // "41:20 left", not "-41:20" — the countdown
                            // clock belongs to the full player.
                            Text(player.timeLeftText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .fixedSize()
                        }
                    }
                }
                .padding(12)
                .softTintCard(opacity: 0.85)
            }
        } else {
            EmptyView()
        }
    }

    // One List rather than a ScrollView around it: the reorder and swipe machinery below both come
    // from being a List (see the note by the ForEach), and a scroll view around a scroll view is
    // the same fight over gestures that `SwipeToRemove`…
    private var list: some View {
        List {
            Section {
                header
                Text("\(queue.count) episode\(queue.count == 1 ? "" : "s") · \(remainingText) left")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                playingCard
                    .padding(.top, 8)
            }
            .listRowBackground(Color.clear)
            // The 8 at the top is what Latest and Playlists give their own titles.
            .listRowInsets(EdgeInsets(top: 0, leading: Metrics.gutter, bottom: 0, trailing: Metrics.gutter))
            .listRowSeparator(.hidden)

            Section {
                Text("THEN")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 18, leading: Metrics.gutter, bottom: 0, trailing: Metrics.gutter))
                    .listRowSeparator(.hidden)

                // Not edit mode.
                ForEach(Array(queue.enumerated()), id: \.element.id) { index, episode in
                    // The app's own swipe rather than the List's.
                    VStack(spacing: 0) {
                        SwipeToRemove(
                            title: "Remove",
                            symbol: "minus.circle",
                            tint: .appAccent,
                            action: { player.removeFromQueue(episode) },
                            onTap: { selected = episode }
                        ) {
                            // Inside the swipe, so the block reaches the screen edge
                            // while the row keeps the app's gutter.
                            UpNextRow(number: index + 1, episode: episode, isEditing: isEditing)
                                .padding(.horizontal, Metrics.gutter)
                        }

                        // Ruled between rows, as the mockup has it — and outside the swipe, so the
                        // hairline stays put while the row slides rather than travelling with it or
                        // disappearing under the button.
                        if index < queue.count - 1 {
                            Divider()
                                .opacity(0.35)
                                .padding(.horizontal, Metrics.gutter)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }
                .onMove { from, to in
                    var reordered = queue
                    reordered.move(fromOffsets: from, toOffset: to)
                    player.setQueueOrder(reordered)
                }
            }
        }
        .reportsScrollToDock()
        .scrollsToTop(on: .upNext)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // The header, the count line and the section labels are all shorter
        // than a list row's 44pt floor, which would otherwise pad each of them
        // out and lose the spacing this screen is laid out on.
        .environment(\.defaultMinListRowHeight, 0)
    }

    private var remainingText: String {
        let seconds = queue.reduce(0.0) { $0 + max($1.duration - $1.playbackPosition, 0) }
        return Episode.durationFormatter(seconds)
    }
}

/// One queued episode: its place in line, what it is, and something to grab.
private struct UpNextRow: View {
    var number: Int
    var episode: Episode
    var isEditing: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 22)

            ArtworkView(episode: episode, cornerRadius: 12, maxPixelSize: ArtworkCache.rowPixels)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text("\(episode.podcastTitle) · \(episode.publishedText) · \(episode.durationText)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(episode.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)

            // Advertises that the row moves.
            Image(systemName: "line.3.horizontal")
                .font(.body)
                .foregroundStyle(isEditing ? .primary : .tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 8)
    }
}
