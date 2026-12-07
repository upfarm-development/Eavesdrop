import SwiftData
import SwiftUI

struct PlaylistsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerEngine.self) private var player

    @Query(sort: \Playlist.sortIndex) private var playlists: [Playlist]
    @Query private var podcasts: [Podcast]

    @Environment(\.modelContext) private var context

    @State private var showingEditor = false
    @State private var editing: Playlist?
    @State private var pendingDeletion: Playlist?
    @State private var selectedPlaylist: Playlist?
    /// Counted once per change of input, not once per card per body pass.
    @State private var counts: [PersistentIdentifier: Int] = [:]
    /// Rises on every Play, so a resolve that comes back late can tell it has
    /// been overtaken by a newer one. See `play(_:)`.
    @State private var playRequests = 0

    /// What the wide window's side panel is showing, if anything.
    @State private var inspected: Playlist?
    /// Bumped by the root when this tab is tapped while already showing.
    var closePanelRequests: Int = 0
    /// True while the player holds the window's panel. Everything pushes then,
    /// and what the panel was showing moves across rather than being discarded.
    var playerTakesPanel: Bool = false
    /// Width the player's panel is taking out of the window, divider included.
    var reservedWidth: CGFloat = 0

    @Environment(\.windowSize) private var windowSize

    private var opensInPanel: Bool { SidePanelMetrics.fits(windowSize) && !playerTakesPanel }

    var body: some View {
        SidePanelLayout(isOpen: inspected != nil, reservedWidth: reservedWidth) {
            playlistsStack
        } panel: {
            if let inspected {
                PlaylistsPanel(playlist: inspected, onClose: { self.inspected = nil })
                    .id(inspected)
            }
        }
    }

    private var playlistsStack: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    header

                    if playlists.isEmpty {
                        EmptyStateView(
                            symbol: "list.star",
                            title: "No playlists yet",
                            message: "Build a list from the podcasts you choose — unplayed only, downloads only, capped at whatever length you like.",
                            actionTitle: "New Playlist",
                            action: { showingEditor = true }
                        )
                        .frame(maxWidth: .infinity, minHeight: 420)
                    } else {
                        grid
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.bottom, 26)
            }
            .reportsScrollToDock()
            .scrollsToTop(on: .playlists)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .confirmationDialog(
                "Delete “\(pendingDeletion?.name ?? "")”?",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Playlist", role: .destructive) {
                    if let playlist = pendingDeletion { library.deletePlaylist(playlist) }
                    pendingDeletion = nil
                }
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            } message: {
                Text("The playlist and its filters are removed. Your podcasts and episodes are untouched.")
            }
            .background { AmbientBackground(softTint: Color(hex: 0xeee3dc)) }
            .interactivePopEnabled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedPlaylist) { PlaylistDetailView(playlist: $0) }
            .dismissesPanel(when: inspected != nil) { inspected = nil }
            // Tapping the tab you are already on is the way back, as on Home:
            // the panel closes, and a playlist pushed on the phone is popped —
            // with whatever was opened from inside it, which sits above it.
            .onChange(of: closePanelRequests) {
                inspected = nil
                selectedPlaylist = nil
            }
            // The player wants the column. The playlist that was in the panel
            // moves into this tab's own stack rather than closing, and returns to
            // the panel when the player gives the column back.
            .onChange(of: playerTakesPanel) { _, taken in
                if taken {
                    if let inspected {
                        selectedPlaylist = inspected
                        self.inspected = nil
                    }
                } else if let selectedPlaylist {
                    inspected = selectedPlaylist
                    self.selectedPlaylist = nil
                }
            }
            .sheet(isPresented: $showingEditor) {
                PlaylistEditorSheet(playlist: nil)
            }
            .sheet(item: $editing) { playlist in
                PlaylistEditorSheet(playlist: playlist)
            }
            .task(id: countsKey) { await rebuildCounts() }
        }
    }

    private var header: some View {
        PageHeader(title: "Playlists") {
            Button {
                editing = nil
                showingEditor = true
            } label: {
                HStack(spacing: 4) {
                    Text("+")
                        .font(.system(size: 18, weight: .semibold))
                        .offset(y: -1)
                    Text("New")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(Color.appAccent)
                .frame(height: 40)
                .padding(.horizontal, 16)
                .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel("New Playlist")
        }
    }

    /// Everything a count depends on, and nothing that costs anything to read.
    /// Deliberately excludes the episodes themselves — asking how many there are
    /// is the expensive question this exists to stop asking.
    private var countsKey: String {
        let shape = playlists.map { playlist in
            [
                String(describing: playlist.persistentModelID),
                String(playlist.includesAllPodcasts),
                String(playlist.onlyUnplayed),
                String(playlist.onlyDownloaded),
                String(playlist.onlyInProgress),
                String(playlist.episodeLimit)
            ].joined(separator: ":")
        }
        return (shape + [String(LibraryMetrics.shared.generation)]).joined(separator: "|")
    }

    private func rebuildCounts() async {
        // Let the tab arrive first.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }

        // Read on the main actor — these are main-bound models — then hand plain
        // values to a context that isn't.
        let specs = playlists.map { playlist in
            PlaylistCountSpec(
                id: playlist.persistentModelID,
                includesAllPodcasts: playlist.includesAllPodcasts,
                onlyUnplayed: playlist.onlyUnplayed,
                onlyDownloaded: playlist.onlyDownloaded,
                onlyInProgress: playlist.onlyInProgress,
                episodeLimit: playlist.episodeLimit,
                feedPrefixes: playlist.includesAllPodcasts
                    ? []
                    : playlist.podcasts.map { Episode.identity(feedURL: $0.feedURL, guid: "") }
            )
        }

#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
#endif
        let tallied = await PlaylistCounts.tally(specs, in: context.container)
        guard !Task.isCancelled else { return }
        counts = tallied
#if DEBUG || PERF_LOGGING
        Diagnostics.log(String(
            format: "playlist counts (%d) took %.0fms off-main",
            specs.count,
            (CFAbsoluteTimeGetCurrent() - started) * 1000
        ))
#endif
    }

    // Adaptive rather than counted: one column on a phone, two on an iPad,
    // three on the 13-inch — the same card, never stretched to a width where
    // its artwork stack rattles around.
    private var grid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 340), spacing: 12, alignment: .top)],
            spacing: 12
        ) {
            ForEach(playlists) { playlist in
                // Confirmed rather than immediate: a playlist carries filters and
                // a podcast selection that can't be reconstructed by undoing.
                SwipeToRemove(
                    title: "Delete",
                    symbol: "trash",
                    action: { pendingDeletion = playlist },
                    onTap: { open(playlist) }
                ) {
                    PlaylistCard(
                        // Unwrapped, not defaulted to zero: counting is deliberately deferred a
                        // beat, and a playlist that has not been counted yet is not a playlist with
                        // nothing in it.
                        playlist: playlist,
                        episodeCount: counts[playlist.persistentModelID],
                        onPlay: { play(playlist) }
                    )
                }
                .contextMenu {
                    Button("Play", systemImage: "play.fill") { play(playlist) }
                    Button("Edit", systemImage: "pencil") { editing = playlist }
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        library.deletePlaylist(playlist)
                    }
                }
            }
        }
    }

    /// Beside the list where there is room for both, over it where there is not.
    private func open(_ playlist: Playlist) {
        if opensInPanel {
            inspected = playlist
        } else {
            selectedPlaylist = playlist
        }
    }

    /// Play everything in a playlist, resolved the same way the playlist's own page resolves it —
    /// off the main actor, so a cold library doesn't hold the menu open while it reads from disk.
    private func play(_ playlist: Playlist) {
        playRequests += 1
        let request = playRequests
        let spec = PlaylistContentSpec(playlist, library: podcasts)
        let container = context.container

        Task {
            let identifiers = await PlaylistContents.resolve(spec, in: container)
            guard request == playRequests else { return }

            let episodes = context.episodes(identifiedBy: identifiers)
            guard let first = episodes.first else { return }
            player.play(first)
            player.setUpNext(Array(episodes.dropFirst()))
        }
    }
}

/// Playlists' side panel: one playlist, with its own stack so an episode opened
/// from it lands inside the panel and the list of playlists stays put.
private struct PlaylistsPanel: View {
    var playlist: Playlist
    /// Shuts the panel, for a view at its root that has asked to leave.
    var onClose: () -> Void

    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            // Handed only to the root — see `InspectorPanel`.
            PlaylistDetailView(playlist: playlist, onClosePanel: onClose)
                // The panel is its own navigation stack, so the swipe-back has to be
                // claimed here too — without it a show pushed inside a panel can only be
                // left by its chevron.
                .interactivePopEnabled()
                .navigationDestination(for: Podcast.self) { PodcastDetailView(podcast: $0) }
                .navigationDestination(for: Episode.self) { EpisodeDetailView(episode: $0) }
        }
        .environment(\.panelOpenPodcast) { podcast in
            path.append(podcast)
        }
    }
}

struct PlaylistCard: View {
    var playlist: Playlist
    /// Nil until the count comes back, which is a beat after the cards do — distinct from zero,
    /// which is a real answer.
    var episodeCount: Int?
    var onPlay: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isEmpty: Bool { episodeCount == 0 }
    private var isKnown: Bool { episodeCount != nil }

    var body: some View {
        HStack(spacing: 14) {
            StackedArtworkView(
                urls: playlist.coverArtworkURLs,
                cornerRadius: 16,
                placeholderSymbol: playlist.symbol,
                tint: playlist.tint.color
            )
            .frame(width: 84, height: 84)

            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.name)
                    .font(.system(size: 19, weight: .bold))
                    .tracking(-0.19)
                    .lineLimit(1)

                Text(playlist.filterSummary)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                // The accent colour, not the playlist's own tint.
                if let episodeCount, episodeCount > 0 {
                    Text("\(episodeCount) episode\(episodeCount == 1 ? "" : "s")")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.appAccent)
                } else if isEmpty {
                    Text("Nothing new right now")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                } else {
                    // Holds the line's height while the tally is still being
                    // worked out, so the card doesn't resize under the reader.
                    Text(" ")
                        .font(.system(size: 13, weight: .semibold))
                }
            }

            Spacer(minLength: 0)

            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    // Dimmed only for a playlist known to be empty.
                    .foregroundStyle(isEmpty ? Color.primary.opacity(0.35) : Metrics.filledControlGlyph(colorScheme))
                    .frame(width: 44, height: 44)
                    .background {
                        Circle().fill(isEmpty ? Color.primary.opacity(0.08) : Metrics.filledControl(colorScheme))
                    }
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)
            .accessibilityLabel("Play \(playlist.name)")
        }
        .padding(14)
        .softTintCard(opacity: 0.8, radius: 24)
        .contentShape(.rect)
    }
}
