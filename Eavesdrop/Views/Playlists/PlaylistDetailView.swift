import SwiftData
import SwiftUI

struct PlaylistDetailView: View {
    var playlist: Playlist
    /// Shuts the iPad's side panel, when this page *is* the panel's root.
    var onClosePanel: (() -> Void)? = nil

    @Environment(LibraryStore.self) private var library
    @Environment(\.modelContext) private var context
    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.appSettings) private var settings
    @Environment(\.dismiss) private var dismiss

    @Query private var podcasts: [Podcast]

    @State private var showingEditor = false
    /// The show a row was sent to, pushed from here rather than through a path the caller owns.
    @State private var openedPodcast: Podcast?
    /// Where a row's long-press "View Episode" sends it — a tap on the row
    /// itself now expands the shelf in place instead.
    @State private var selectedEpisode: Episode?
    /// Which episode card is open. One at a time.
    @State private var expandedEpisodeID: String?

    /// Resolved once and held, rather than worked out wherever it is read.
    @State private var episodes: [Episode] = []

    /// Whether the list above has been worked out even once.
    @State private var hasResolved = false

    /// Everything the contents depend on that is cheap to read. Not the episodes
    /// themselves — working those out is the expensive question this exists to
    /// stop asking on every redraw.
    private var contentsKey: String {
        [
            String(describing: playlist.persistentModelID),
            String(playlist.includesAllPodcasts),
            String(playlist.onlyUnplayed),
            String(playlist.onlyDownloaded),
            String(playlist.onlyInProgress),
            String(playlist.episodeLimit),
            String(playlist.sortRaw),
            String(podcasts.count),
            String(LibraryMetrics.shared.generation)
        ].joined(separator: ":")
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                topBar
                header

                if episodes.isEmpty {
                    if hasResolved {
                        EmptyStateView(
                            symbol: "line.3.horizontal.decrease.circle",
                            title: "Nothing matches",
                            message: "No episodes fit this playlist's sources and filters right now.",
                            actionTitle: "Edit Playlist",
                            action: { showingEditor = true }
                        )
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    // The same card Latest draws, for the same reason: a
                    // playlist mixes shows, so the show's name and its colour
                    // are what a row is found by.
                    LazyVStack(spacing: Metrics.episodeCardGap) {
                        ForEach(episodes) { episode in
                            EpisodeRow(
                                episode: episode,
                                showsArtwork: true,
                                showsPodcastName: true,
                                // The episode's own art, not the show's — the
                                // one thing that tells two rows of the same
                                // show apart inside a playlist.
                                openPodcast: { openedPodcast = $0 },
                                onOpenEpisode: { selectedEpisode = $0 },
                                expanded: $expandedEpisodeID
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.softTintGutter)
            .padding(.bottom, 28)
        }
        // Resolved when the page opens and whenever the playlist's own rules or
        // the library beneath it change — not on every redraw.
        .task(id: contentsKey) { await resolveContents() }
        .background { AmbientBackground(artwork: (settings?.artworkTintedPages ?? true) ? playlist.coverArtworkURLs.first : nil) }
        // Same as the podcast page: a pushed page has to report its own
        // scroll or the dock never folds over it.
        .reportsScrollToDock()
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $openedPodcast) { PodcastDetailView(podcast: $0) }
        .navigationDestination(item: $selectedEpisode) { EpisodeDetailView(episode: $0) }
        .sheet(isPresented: $showingEditor) {
            PlaylistEditorSheet(playlist: playlist)
        }
    }

    /// Out of here, by whichever route this page was reached.
    private func leave() {
        if let onClosePanel {
            onClosePanel()
        } else {
            dismiss()
        }
    }

    /// Back chevron and "···", drawn in the content beside the playlist's own
    /// header rather than in an otherwise-empty system bar.
    private var topBar: some View {
        HStack {
            Button {
                leave()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Metrics.adaptiveInk)
                    .frame(width: 40, height: 40)
                    .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel("Back")

            Spacer()

            Menu {
                Button("Edit Playlist", systemImage: "pencil") { showingEditor = true }
                Button("Download All", systemImage: "arrow.down.circle") {
                    for episode in episodes where !episode.isDownloaded {
                        downloads.download(episode, allowCellular: settings?.allowCellularDownloads ?? false, jumpQueue: true)
                    }
                }
                Button("Queue All", systemImage: "text.badge.plus") {
                    for episode in episodes { player.enqueue(episode) }
                }
                Divider()
                Button("Delete Playlist", systemImage: "trash", role: .destructive) {
                    library.deletePlaylist(playlist)
                    leave()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Metrics.adaptiveInk)
                    .frame(width: 40, height: 40)
                    .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel("More")
        }
    }

    /// Works the contents out elsewhere, then brings back only what is shown.
    private func resolveContents() async {
        let spec = PlaylistContentSpec(playlist, library: podcasts)

#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
        let identifiers = await PlaylistContents.resolve(spec, in: context.container)
        let resolved = CFAbsoluteTimeGetCurrent()
        guard !Task.isCancelled else { return }
        episodes = context.episodes(identifiedBy: identifiers)
        hasResolved = true
        Diagnostics.log(String(
            format: "playlist %@ resolved %d episodes in %.0fms off-main, %.0fms on",
            playlist.name,
            episodes.count,
            (resolved - started) * 1_000,
            (CFAbsoluteTimeGetCurrent() - resolved) * 1_000
        ))
#else
        let identifiers = await PlaylistContents.resolve(spec, in: context.container)
        guard !Task.isCancelled else { return }
        episodes = context.episodes(identifiedBy: identifiers)
        hasResolved = true
#endif
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            StackedArtworkView(
                urls: playlist.coverArtworkURLs,
                cornerRadius: Metrics.softTintTileRadius,
                placeholderSymbol: playlist.symbol,
                tint: playlist.tint.color
            )
            .frame(width: 124, height: 124)
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)

            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.22)
                    .lineLimit(2)
                Text(playlist.filterSummary)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                // The accent colour, the same as the count on the playlist
                // card outside. The same fact should not change colour
                // depending on which screen it is read from.
                Text("\(episodes.count) episode\(episodes.count == 1 ? "" : "s") · \(totalDurationText)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appAccent)

                HStack(spacing: 8) {
                    Button {
                        playAll()
                    } label: {
                        // The arrow alone, as on a podcast's page: the word was
                        // cut off beside the sort pill in the column's width.
                        Image(systemName: "play.fill")
                            .frame(width: 44, height: 22)
                    }
                    .buttonStyle(.softTintPrimaryCompact)
                    .disabled(episodes.isEmpty)
                    .accessibilityLabel("Play all")

                    sortMenu
                }
                .padding(.top, 8)
            }
        }
        .padding(.top, 6)
    }

    /// The playlist already stored its own sort; it was only reachable from the
    /// editor sheet, which is a long way to go to flip the order.
    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: sortBinding) {
                ForEach(EpisodeSort.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(playlist.sort.label)
                    .lineLimit(1)
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 11, weight: .bold))
            }
            // Compact, for the same reason as "Play all" beside it: the two
            // share the narrow column next to the 124pt artwork.
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.appAccent)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .softTintCard(opacity: 0.55)
        }
        .fixedSize()
        .accessibilityLabel("Sort: \(playlist.sort.label)")
    }

    private var sortBinding: Binding<EpisodeSort> {
        Binding(
            get: { playlist.sort },
            set: {
                playlist.sort = $0
                library.save()
            }
        )
    }

    private var totalDurationText: String {
        let total = episodes.reduce(0.0) { $0 + ($1.isPlayed ? 0 : $1.remainingSeconds) }
        return Episode.durationFormatter(total)
    }

    private func playAll() {
        guard let first = episodes.first else { return }
        player.play(first)
        player.setUpNext(Array(episodes.dropFirst()))
    }
}
