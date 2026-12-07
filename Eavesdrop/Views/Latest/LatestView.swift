import SwiftData
import SwiftUI
import UIKit

/// What the shows you follow have published lately.
struct LatestView: View {
    @Environment(\.modelContext) private var context
    @Environment(PlayerEngine.self) private var player
    @Environment(LibraryStore.self) private var library

    /// Defaults to outstanding only, so it reads as an inbox — with the whole
    /// fortnight a switch away, because an inbox you cannot look behind is one
    /// that loses things.
    @AppStorage("latestShowsEverything") private var showsEverything = false
    /// Narrows the feed to the shows set to follow new episodes — the ones whose arrivals are meant
    /// to reach you, as opposed to the ones kept around to dip into.
    @AppStorage("latestFollowedOnly") private var followedOnly = true
    /// Feeds chosen by hand, newline-separated because `AppStorage` holds no
    /// arrays. Empty means the filter has never been set up, which is why
    /// choosing it opens the picker rather than hiding everything.
    @AppStorage("latestChosenFeeds") private var chosenFeedsRaw = ""
    @State private var showingChooser = false

    private var chosenFeeds: Set<String> {
        Set(chosenFeedsRaw.split(separator: "\n").map(String.init))
    }

    /// Which of the three the list is on. Stored as the two flags it already had,
    /// so nothing has to migrate: "chosen" simply means the set is not empty.
    private enum Source: Hashable { case all, following, chosen }

    private var source: Source {
        if !chosenFeeds.isEmpty { return .chosen }
        return followedOnly ? .following : .all
    }

    @State private var episodes: [Episode] = []
    /// Feed URLs of the shows set to follow new episodes, worked out once per
    /// reload rather than per row: the answer needs the global settings and the
    /// show's own override, which is a lookup no predicate can do.
    @State private var followedFeeds: Set<String> = []
    /// The sweep this list was last built from, so the observer below can tell a
    /// change it has already handled from one it has not.
    @State private var reloadedFor: Date?
    @State private var selected: Episode?
    @State private var path = NavigationPath()
    /// The wash at the top of the screen: the newest visible episode's own podcast colour, since —
    /// unlike every other screen's fixed tint — what counts as "newest" here changes with the feed
    /// itself.
    @State private var wash: Color = Color(hex: 0xeee7db)
    /// Which episode card is open. One at a time, across the whole feed rather
    /// than per day group — the reader is reading one thing.
    @State private var expandedEpisodeID: String?

    /// What the wide window's side panel is showing, if anything.
    @State private var inspected: Episode?
    /// Bumped by the root when this tab is tapped while already showing.
    var closePanelRequests: Int = 0
    /// True while the player holds the window's panel. Two panels and a list do
    /// not fit, so everything pushes then — and what the panel was showing moves
    /// across rather than being thrown away.
    var playerTakesPanel: Bool = false
    /// Width the player's panel is taking out of the window, divider included.
    var reservedWidth: CGFloat = 0

    @Environment(\.windowSize) private var windowSize

    private var opensInPanel: Bool { SidePanelMetrics.fits(windowSize) && !playerTakesPanel }

    var body: some View {
        SidePanelLayout(isOpen: inspected != nil, reservedWidth: reservedWidth) {
            feedStack
        } panel: {
            if let inspected {
                LatestPanel(episode: inspected, onClose: { self.inspected = nil })
                    .id(inspected)
            }
        }
    }

    private var feedStack: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, Metrics.gutter)

                if visible.isEmpty {
                    emptyState
                } else {
                    feed
                }
            }
            // The empty state has an intrinsic size and no wish to grow, so without this the
            // background painted a band across the middle of a white screen.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dismissesPanel(when: inspected != nil) { inspected = nil }
            // Tapping the Latest tab again also leaves a show opened from a
            // card's thumbnail, which is pushed on this view's own path.
            .onChange(of: closePanelRequests) {
                inspected = nil
                path = NavigationPath()
            }
            // The player wants the column. What was in the panel moves into this
            // tab's own stack rather than vanishing, and comes back when the
            // player gives the column up — the same bargain the library makes.
            .onChange(of: playerTakesPanel) { _, taken in
                if taken {
                    if let inspected {
                        selected = inspected
                        self.inspected = nil
                    }
                } else if let selected {
                    inspected = selected
                    self.selected = nil
                }
            }
            .background { AmbientBackground(softTint: wash) }
            .task(id: days.first?.episodes.first?.id) { await resolveWash() }
            .reportsScrollToDock()
            .scrollsToTop(on: .latest)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .interactivePopEnabled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Podcast.self) { PodcastDetailView(podcast: $0) }
            .navigationDestination(item: $selected) { EpisodeDetailView(episode: $0) }
            // The list is rebuilt *before* this returns, deliberately.
            .refreshable {
                await library.refreshAllDetached(force: true, announce: true)
                reload()
            }
            .task { reload() }
            // The library changing under it is the normal case: a refresh lands while this is open,
            // or an episode is played from the player.
            .onChange(of: library.lastRefreshedAll) { _, swept in
                guard swept != reloadedFor else { return }
                reload()
            }
            .onChange(of: showsEverything) { reload() }
            .onChange(of: followedOnly) { reload() }
            .onChange(of: chosenFeedsRaw) { reload() }
            .sheet(isPresented: $showingChooser) {
                LatestFeedChooser(selection: Binding(
                    get: { chosenFeeds },
                    set: { chosenFeedsRaw = $0.sorted().joined(separator: "\n") }
                ))
            }
        }
    }

    private var header: some View {
        PageHeader(title: "Latest") {
            Menu {
                Picker("Show", selection: $showsEverything) {
                    Text("Not Played").tag(false)
                    Text("Everything").tag(true)
                }

                Divider()

                Picker("From", selection: Binding(
                    get: { source },
                    set: { pick($0) }
                )) {
                    Label("All Podcasts", systemImage: "square.stack").tag(Source.all)
                    Label("Followed Podcasts", systemImage: "bell.badge").tag(Source.following)
                    Label("Chosen Podcasts", systemImage: "checklist").tag(Source.chosen)
                }

                if source == .chosen {
                    Button("Choose Podcasts…", systemImage: "checklist") {
                        showingChooser = true
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(filterSummaryText)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.appAccent)
                .frame(height: 36)
                .padding(.horizontal, 14)
                .softTintCard(opacity: 0.6, radius: 18)
            }
            .accessibilityLabel("Filter: \(filterSummaryText)")
        }
    }

    /// What the pill reads, composed from the two flags rather than stored
    /// separately — the same rule `isFiltered` already goes by.
    private var filterSummaryText: String {
        let played = showsEverything ? "Everything" : "Not played"
        let from: String
        switch source {
        case .all: from = "All"
        case .following: from = "Followed"
        case .chosen: from = "Chosen"
        }
        return "\(played) · \(from)"
    }

    /// The newest visible episode's own podcast colour — Latest's own tint
    /// changes with the feed, unlike every other screen's fixed one.
    private func resolveWash() async {
        guard let episode = days.first?.episodes.first,
              let url = library.podcast(for: episode)?.artworkImageURL else { return }
        await ArtworkColour.shared.prepare(url)
        guard let hero = ArtworkColour.shared.colour(for: url) else { return }
        wash = SoftTintWash.pale(hero)
    }

    private var feed: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(days, id: \.day) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(dayLabel(group.day).uppercased())
                            .font(.system(size: 13, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Metrics.softTintGutter)

                        // The window, not this pane.
                        if SidePanelMetrics.fits(windowSize) {
                            // Cards, two or three across.
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 420), spacing: 14, alignment: .top)],
                                spacing: 14
                            ) {
                                ForEach(group.episodes) { episode in
                                    LatestCard(
                                        episode: episode,
                                        onPlay: { play($0) },
                                        onOpen: { open($0) },
                                        onOpenPodcast: { path.append($0) },
                                        onDismiss: { dismiss(episode) },
                                        expanded: $expandedEpisodeID
                                    )
                                    // Dismissed, not played — the card dims its
                                    // own text for played now and stays
                                    // readable, the same rule the phone follows.
                                    .opacity(episode.dismissedAt != nil ? 0.45 : 1)
                                }
                            }
                            .padding(.horizontal, Metrics.softTintGutter)
                        } else {
                            // Cards, spaced. No rules between them: the card
                            // edges do the separating, and a hairline between
                            // two of them is a line drawn on nothing.
                            LazyVStack(spacing: Metrics.episodeCardGap) {
                                ForEach(group.episodes) { episode in
                                    // The same gesture as the queue, in the same direction, doing
                                    // the same kind of thing: taking something out of a list
                                    // without touching the library.
                                    SwipeToRemove(
                                        title: "Dismiss",
                                        symbol: "minus.circle",
                                        tint: .appAccent,
                                        action: { dismiss(episode) }
                                    ) {
                                        EpisodeRow(
                                            episode: episode,
                                            showsArtwork: true,
                                            showsPodcastName: true,
                                            showsDate: false,
                                            onPlay: { play($0) },
                                            usesPodcastArtwork: true,
                                            openPodcast: { path.append($0) },
                                            onOpenEpisode: { open($0) },
                                            expanded: $expandedEpisodeID
                                        )
                                        .padding(.horizontal, Metrics.softTintGutter)
                                        // Dismissed, not played: a played card dims its own text
                                        // and stays readable, which is the point of the card.
                                        .opacity(episode.dismissedAt != nil ? 0.45 : 1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 10)
            .padding(.bottom, 26)
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            symbol: "sparkles",
            title: showsEverything ? "Nothing new" : "All caught up",
            message: emptyMessage
        )
        // Takes the room under the heading rather than sharing it.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyMessage: String {
        // Says which filter is responsible. An empty screen is only useful if it
        // names the rule that emptied it.
        if source == .chosen {
            return "None of the podcasts you chose have published in the last fortnight. Change the selection, or switch the filter to all podcasts."
        }
        if source == .following {
            return "No shows set to follow new episodes have published in the last fortnight. Turn that filter off to see everything, or switch it on for a show in its settings."
        }
        if showsEverything {
            return "Episodes published in the last fortnight by the shows you follow appear here."
        }
        return "Everything published in the last fortnight has been played or dismissed. Switch the filter to Everything to see it again."
    }

    // MARK: - Data

    /// Held in state rather than queried live: the filter reads a property that no predicate can
    /// see through — an episode is outstanding when it is neither played nor dismissed — and a
    /// `@Query` re-running on every playback position write would…
    private var visible: [Episode] {
        episodes.filter { episode in
            if !showsEverything, !LatestEpisodes.isOutstanding(episode) { return false }
            switch source {
            case .all: break
            case .following: if !followedFeeds.contains(episode.feedURL) { return false }
            case .chosen: if !chosenFeeds.contains(episode.feedURL) { return false }
            }
            return true
        }
    }

    /// The feed, grouped by day.
    private var days: [(day: Date, episodes: [Episode])] {
#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
        defer { DaysCost.record(CFAbsoluteTimeGetCurrent() - started, count: episodes.count) }
#endif
        return LatestEpisodes.groupedByDay(visible)
    }

    /// Whether anything is being held back, so the button can say so. The default
    /// state hides played and dismissed episodes, which is itself a filter — the
    /// glyph would be filled from the first launch if it went by that alone.
    private var isFiltered: Bool {
        showsEverything || source != .all
    }

    /// Switching source. Choosing the third opens the picker straight away — an
    /// empty set would otherwise leave a blank screen and no clue what to do
    /// about it.
    private func pick(_ new: Source) {
        switch new {
        case .all:
            followedOnly = false
            chosenFeedsRaw = ""
        case .following:
            followedOnly = true
            chosenFeedsRaw = ""
        case .chosen:
            showingChooser = true
        }
        reload()
    }

    private func reload() {
#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
#endif
        episodes = LatestEpisodes.fetch(in: context)
        followedFeeds = LatestEpisodes.feedsFollowingNewEpisodes(in: context)
        reloadedFor = library.lastRefreshedAll
#if DEBUG || PERF_LOGGING
        Diagnostics.log(String(
            format: "latest reload: %d episodes, %d followed feeds in %.1fms",
            episodes.count, followedFeeds.count,
            (CFAbsoluteTimeGetCurrent() - started) * 1000
        ))
#endif
    }

    private func dismiss(_ episode: Episode) {
        episode.dismissedAt = .now
        library.save()
        // Not removed from `episodes`: the filter decides what shows, so the row
        // leaves under Not Played and stays, dimmed, under Everything.
        if showsEverything { reload() }
    }

    /// Plays it and leaves the queue alone.
    private func play(_ episode: Episode) {
        player.play(episode)
    }

    /// Beside the list where there is room for both, over it where there is not.
    private func open(_ episode: Episode) {
        if opensInPanel {
            inspected = episode
        } else {
            selected = episode
        }
    }

    private func dayLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: day, to: .now).day ?? 0
        if days < 7 { return day.formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(day, equalTo: .now, toGranularity: .year) {
            return day.formatted(.dateTime.month(.wide).day())
        }
        return day.formatted(.dateTime.month(.wide).day().year())
    }
}

/// Latest's side panel: one episode, with its own stack so a show opened from it
/// lands inside the panel rather than pushing the list behind it.
private struct LatestPanel: View {
    var episode: Episode
    /// Shuts the panel, for a view at its root that has asked to leave.
    var onClose: () -> Void

    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            // Handed only to the root — see `InspectorPanel`.
            EpisodeDetailView(episode: episode, onClosePanel: onClose)
                // The panel is its own navigation stack, so the swipe-back has to be
                // claimed here too — without it a show pushed inside a panel can only be
                // left by its chevron.
                .interactivePopEnabled()
                .navigationDestination(for: Podcast.self) { PodcastDetailView(podcast: $0) }
                .navigationDestination(for: Episode.self) { EpisodeDetailView(episode: $0) }
        }
        // Tells anything shared that it is inside a panel and should push within
        // it — without this a show opened from here resolves against the list's
        // stack and takes the whole tab.
        .environment(\.panelOpenPodcast) { podcast in
            path.append(podcast)
        }
    }
}

/// One episode as a card, for wide windows.
private struct LatestCard: View {
    var episode: Episode
    var onPlay: (Episode) -> Void
    var onOpen: (Episode) -> Void
    var onOpenPodcast: (Podcast) -> Void
    var onDismiss: () -> Void
    /// Which card in the grid is open. The row owns none of this — see
    /// `EpisodeRow.expanded` — and without it passed down the grid was the one
    /// place in the app where a card could never be opened at all.
    var expanded: Binding<String?>

    @Environment(LibraryStore.self) private var library

    @State private var infoHeight: CGFloat = 120

    var body: some View {
        // Not a Button any more.
        HStack(alignment: .top, spacing: 12) {
            // The card's own cover rather than the row's, since it is sized from
            // the row's height — but it goes to the same place a row's cover
            // does.
            Button {
                if let podcast = library.podcast(for: episode) { onOpenPodcast(podcast) }
            } label: {
                ArtworkView(podcastFor: episode, cornerRadius: 12, maxPixelSize: ArtworkCache.thumbnailPixels)
                    .frame(width: infoHeight, height: infoHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Go to \(episode.podcastTitle)")

            EpisodeRow(
                episode: episode,
                showsArtwork: false,
                showsPodcastName: true,
                showsDate: false,
                onPlay: onPlay,
                openPodcast: onOpenPodcast,
                onOpenEpisode: onOpen,
                onDismiss: onDismiss,
                expanded: expanded,
                drawsCard: false
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { infoHeight = $0 }
        }
        .padding(12)
        // The same surface every other episode card in the app uses. This was
        // the last `.thinMaterial` card left, and beside a `softTintCard` it
        // reads as a different kind of object.
        .softTintCard(opacity: episode.isPlayed ? 0.4 : 0.6, radius: Metrics.episodeCardRadius)
    }
}

#if DEBUG || PERF_LOGGING
/// How much of a scroll is spent regrouping Latest.
@MainActor
enum DaysCost {
    private static var passes = 0
    private static var total: Double = 0
    private static var windowStart = CFAbsoluteTimeGetCurrent()

    static func record(_ seconds: Double, count: Int) {
        passes += 1
        total += seconds
        let now = CFAbsoluteTimeGetCurrent()
        guard now - windowStart >= 1 else { return }
        if total * 1000 > 4 {
            Diagnostics.log(String(
                format: "latest days: %d passes, %.1fms total, %d episodes",
                passes, total * 1000, count
            ))
        }
        passes = 0
        total = 0
        windowStart = now
    }
}
#endif
