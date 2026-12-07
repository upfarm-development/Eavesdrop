import SwiftData
import SwiftUI

enum EpisodeScope: String, CaseIterable, Identifiable {
    case shelf
    case all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .shelf: "Yours"
        case .all: "All Episodes"
        }
    }

    var shortLabel: String {
        switch self {
        case .shelf: "Yours"
        case .all: "All Episodes"
        }
    }
}

struct PodcastDetailView: View {
    var podcast: Podcast

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.colorScheme) private var colorScheme

    /// Which episode card is open, if any. Owned here rather than by the rows
    /// because only one is ever open: opening a second has to close the first,
    /// and no row can see its neighbours.
    @State private var expandedEpisodeID: String?
    /// Counted in SQLite alongside each list rebuild rather than derived in a
    /// body: both of these are shown while the other scope is selected, so
    /// neither can be read off `currentList`.
    @State private var shelfCount = 0
    @State private var feedCount = 0

    /// Leave played episodes out of All Episodes.
    @AppStorage("hidePlayedInAllEpisodes") private var hidePlayed = false

    @State private var scope: EpisodeScope = .all
    @State private var searchText = ""
    /// Whether the episode search field is showing. Off by default, so the page
    /// spends no room on a field nobody has asked for yet.
    @State private var showingSearch = false
    @FocusState private var searchFocused: Bool
    @State private var currentList: [Episode] = []
    /// The request the visible list was built for, so a change the reader made can
    /// be told apart from one the library made underneath them.
    @State private var builtRequestKey = ""
    /// Whether the opening scope has been decided yet. Nothing is derived before
    /// it has — see `onAppear`.
    @State private var didChooseScope = false
    @State private var didApplyInitialSeason = false
    /// How many episodes a bulk download would take, while it is being confirmed.
    @State private var pendingBulkDownload: Int?

    /// Past this many, downloading the lot is confirmed first. A mis-tap on a
    /// feed with six hundred episodes is a very expensive accident, and the menu
    /// item sits directly under "Add".
    private static let bulkWarningThreshold = 20
    @State private var selectedEpisode: Episode?
    /// The season to open at, when something sent the reader here for one — a
    /// Revisit card promising "Season 2" should land on season 2 rather than on
    /// whatever the page shows by default.
    var initialSeason: Int? = nil
    /// Shuts the iPad's side panel, when this page *is* the panel's root.
    var onClosePanel: (() -> Void)? = nil
    @State private var seasons: [Int] = []
    @State private var season: Int?

    private var rules: ResolvedSettings {
        guard let settings else { return .fallback }
        return podcast.settings(global: settings)
    }

    var body: some View {
        ScrollView {
            // Not pinned: the picker and sort control have no background of their
            // own now, so sticking them over scrolling episodes would overlap.
            LazyVStack(alignment: .leading, spacing: 18) {
                topBar
                if showingSearch { searchField }
                header
                summary

                Section {
                    episodeList
                } header: {
                    listHeader
                }
            }
            // The wider episode-list gutter: the cards carry their own padding
            // inside it, and at 16 they read as edge-to-edge rather than as
            // objects on a page.
            .padding(.horizontal, Metrics.softTintGutter)
            .padding(.bottom, 28)
        }
        // The one screen still on the old accent mesh after the restyle — every
        // sibling took a wash. The mockup's own is a cool blue over the warm base.
        .background { AmbientBackground(softTint: Color(hex: 0xdbe6f7)) }
        // The dock folds under a downward scroll here too.
        .reportsScrollToDock()
        .scrollEdgeEffectStyle(.soft, for: .top)
        // No bar at all.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: derivationKey) { await rebuildLists() }
        .task(id: seasonsKey) { rebuildSeasons() }
        .navigationDestination(item: $selectedEpisode) { EpisodeDetailView(episode: $0) }
        .confirmationDialog(
            "Download \(pendingBulkDownload ?? 0) episodes?",
            isPresented: Binding(
                get: { pendingBulkDownload != nil },
                set: { if !$0 { pendingBulkDownload = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Download \(pendingBulkDownload ?? 0)") {
                downloadAllListed()
                pendingBulkDownload = nil
            }
            Button("Cancel", role: .cancel) { pendingBulkDownload = nil }
        } message: {
            Text("They transfer three at a time, and can be stopped from the downloads list.")
        }
        .refreshable { await library.refreshDetached(podcast) }
        .onAppear {
            // Always Yours, empty or not.
            guard !didChooseScope else { return }
            scope = .shelf
            didChooseScope = true
        }
        // Podcasts that aren't set to pick up episodes automatically are skipped by
        // the background refresh, so opening one is when it gets brought up to date.
        .task { await library.refreshIfStale(podcast) }
    }

    // MARK: - Header

    /// Artwork on the left, everything else stacked beside it — title, author, and
    /// the three actions — so the head of the page costs one artwork's height
    /// instead of two rows.
    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ArtworkView(url: podcast.artworkImageURL, cornerRadius: Metrics.softTintTileRadius)
                .frame(width: 124, height: 124)
                .shadow(color: .black.opacity(0.3), radius: 18, y: 8)

            VStack(alignment: .leading, spacing: 4) {
                // Three lines at 19 rather than two at 22: a show with a long name — "Talk of the
                // Devils: The Athletic FC's Manchester United show" — was being cut off mid-title,
                // and the name is the one thing on this page that has to be complete.
                Text(podcast.title)
                    .font(.system(size: 19, weight: .bold))
                    .tracking(-0.19)
                    .lineLimit(3)

                // Publisher and the feed's size on one line. The count used to
                // sit under the segmented control, where it described a list
                // the reader was already looking at.
                Text(publisherLine)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                // The count pills are gone from here.

                Spacer(minLength: 4)

                actionRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 124, alignment: .top)
        }
        .padding(.top, 6)
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button {
                playFromTop()
            } label: {
                Image(systemName: "play.fill")
                    .frame(width: 44, height: 22)
            }
            .buttonStyle(.softTintPrimaryCompact)
            .disabled(!hasAnyEpisodes)
            .accessibilityLabel("Play")

            Button {
                library.togglePin(podcast)
            } label: {
                Image(systemName: podcast.isPinned ? "pin.fill" : "pin")
                    .frame(width: 28, height: 22)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.softTintSecondaryCompact)
            .accessibilityLabel(podcast.isPinned ? "Unpin" : "Pin to top")

            NavigationLink {
                PodcastSettingsView(podcast: podcast)
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: 28, height: 22)
                    if podcast.overrideCount > 0 {
                        Circle()
                            .fill(Color.appAccent)
                            .frame(width: 6, height: 6)
                            .offset(x: -2, y: 2)
                    }
                }
            }
            .buttonStyle(.softTintSecondaryCompact)
            .accessibilityLabel("Podcast settings")
        }
    }

    @ViewBuilder
    private var summary: some View {
        if !podcast.summary.isEmpty {
            ExpandableText(text: podcast.summary, lineLimit: 1)
        }
    }

    // MARK: - List

    private var listHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The picker doesn't need the full width, so sort rides alongside it
            // rather than claiming a row of its own.
            HStack(spacing: 10) {
                scopeControl
                sortMenu
            }

            if seasons.count > 1 {
                seasonTabs
            }
        }
        .padding(.vertical, 8)
    }

    /// The sort in one word, for the pill. The menu's own labels are written
    /// to be read in a list of alternatives ("Newest published"); a pill is
    /// read on its own, beside a control that already says what it sorts.
    private var sortPillLabel: String {
        if scope == .shelf {
            switch rules.localSort {
            case .newestFirst: return "Newest"
            case .oldestFirst: return "Oldest"
            case .recentlyAdded: return "Added"
            case .oldestAdded: return "Oldest added"
            case .titleAscending: return "A–Z"
            case .shortestFirst: return "Shortest"
            case .longestFirst: return "Longest"
            }
        }
        switch rules.feedSort {
        case .newestFirst: return "Newest"
        case .oldestFirst: return "Oldest"
        case .titleAscending: return "A–Z"
        case .titleDescending: return "Z–A"
        case .shortestFirst: return "Shortest"
        case .longestFirst: return "Longest"
        }
    }

    /// "The Athletic · 534 episodes".
    private var publisherLine: String {
        let author = podcast.displayAuthor
        let count = feedCount
        guard count > 0 else { return author }
        return "\(author) · \(count) episode\(count == 1 ? "" : "s")"
    }

    /// Two segments on an ink-tinted track, the chosen one a white pill.
    private var scopeControl: some View {
        HStack(spacing: 3) {
            ForEach(EpisodeScope.allCases) { option in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { scope = option }
                } label: {
                    HStack(spacing: 6) {
                        Text(option.shortLabel)
                        if option == .shelf, shelfCount > 0 {
                            Text("\(shelfCount)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(scope == option ? Color.primary : .secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background {
                        if scope == option {
                            Capsule()
                                .fill(.white.opacity(colorScheme == .dark ? 0.18 : 1))
                                .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                        }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(scope == option ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(4)
        .background(Capsule().fill(Metrics.softTintInk.opacity(colorScheme == .dark ? 0.35 : 0.06)))
    }

    /// Only shown where a feed actually numbers its seasons, and only when there's
    /// more than one — a single season is just the episode list with extra chrome.
    private var seasonTabs: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                seasonChip(nil, label: "All")
                ForEach(seasons, id: \.self) { number in
                    seasonChip(number, label: "S\(number)")
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func seasonChip(_ value: Int?, label: String) -> some View {
        let isSelected = season == value
        return Button {
            withAnimation(.snappy(duration: 0.2)) { season = value }
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? .white : Color.primary)
                .background(
                    isSelected ? AnyShapeStyle(Color.appAccent) : AnyShapeStyle(.quaternary),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
    }

    /// Descending, so the current season is the first chip after All.
    private var derivedSeasons: [Int] {
        guard settings?.showSeasonTabs ?? false else { return [] }

        let bounds = Episode.identityRange(feedURL: podcast.feedURL)
        let lower = bounds.lower
        let upper = bounds.upper
        let downloaded = DownloadStatus.downloaded.rawValue
        let shelfOnly = scope == .shelf

        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> { episode in
                episode.id >= lower && episode.id < upper
                    && (!shelfOnly
                        || episode.downloadStatusRaw == downloaded
                        || episode.addedAt != nil
                        || episode.isInQueue)
            }
        )
        descriptor.propertiesToFetch = [\.seasonNumber]

        let episodes = (try? context.fetch(descriptor)) ?? []
        return Set(episodes.compactMap(\.seasonNumber)).sorted(by: >)
    }

    private var sortMenu: some View {
        Menu {
            if scope == .shelf {
                Picker("Sort", selection: shelfSortBinding) {
                    ForEach(LocalEpisodeSort.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
            } else {
                Picker("Sort", selection: feedSortBinding) {
                    ForEach(EpisodeSort.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
            }

            Divider()

            if scope == .all {
                Toggle(isOn: $hidePlayed) {
                    Label("Hide Played Episodes", systemImage: "eye.slash")
                }
            }

            if isSortOverridden {
                Button("Follow Global Sort", systemImage: "arrow.counterclockwise") {
                    podcast.clearOverride(scope == .shelf ? .localSort : .feedSort)
                    library.save()
                }
            }
        } label: {
            // Named rather than a pair of arrows: the sort is a thing the page
            // is currently in, and a glyph makes the reader open the menu to
            // find out which.
            HStack(spacing: 4) {
                Text(sortPillLabel)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                if isSortOverridden {
                    Circle()
                        .fill(Color.appAccent)
                        .frame(width: 5, height: 5)
                }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.appAccent)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Capsule().fill(.white.opacity(colorScheme == .dark ? 0.14 : 1)))
        }
        .accessibilityLabel("Sort: \(scope == .shelf ? rules.localSort.label : rules.feedSort.label)")
    }

    @ViewBuilder
    private var episodeList: some View {
        // Bound once: `currentList` sorts the whole feed, and a loaded archive can
        // be several hundred episodes — far too much to redo inside the loop.
        let episodes = currentList

        if episodes.isEmpty {
            // Told apart from an empty feed: with played episodes hidden, a show
            // that is all caught up would otherwise read as a show with nothing
            // in it, and nothing on the page says the filter is on.
            let allPlayed = scope == .all && hidePlayed && feedCount > 0 && searchText.isEmpty && season == nil
            EmptyStateView(
                symbol: scope == .shelf ? "tray" : (allPlayed ? "checkmark.circle" : "waveform.slash"),
                title: scope == .shelf ? "Nothing here yet" : (allPlayed ? "All played" : "No episodes"),
                message: scope == .shelf
                    ? "Download an episode or add one to Up Next and it will show up here."
                    : (allPlayed
                        ? "Every episode is played. Turn off Hide Played Episodes in the sort menu to see them."
                        : "This feed didn't return any playable episodes.")
            )
            .frame(maxWidth: .infinity)
        } else {
            // Cards with a gap between them, not a ruled table. The rules were
            // what made a list of played episodes read as one grey block.
            LazyVStack(spacing: Metrics.episodeCardGap) {
                ForEach(episodes) { episode in
                    SwipeToRemove(
                        title: episode.isDownloaded ? "Delete" : "Remove",
                        symbol: episode.isDownloaded ? "trash" : "minus.circle",
                        isEnabled: episode.isOnShelf,
                        action: { remove(episode) },
                        exitsOnCommit: scope == .shelf
                    ) {
                        EpisodeRow(
                            episode: episode,
                            onPlay: play,
                            onOpenEpisode: { selectedEpisode = $0 },
                            expanded: $expandedEpisodeID,
                            onShelfChange: { leaveShelfIfGone($0) }
                        )
                    }
                    // Out to the left, whichever way it was removed — swiped, or
                    // chosen from a menu.
                    .transition(.asymmetric(
                        insertion: .opacity,
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
                }
            }
        }
    }

    // MARK: - Top bar

    /// Back chevron and "···", drawn in the content beside the show's own header rather than in an
    /// otherwise-empty system bar.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("Search episodes", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .submitLabel(.search)
                .focused($searchFocused)
                .autocorrectionDisabled()

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .softTintCard(opacity: 0.55, radius: 22)
        .onAppear { searchFocused = true }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Out of here, by whichever route this page was reached.
    private func leave() {
        if let onClosePanel {
            onClosePanel()
        } else {
            dismiss()
        }
    }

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

            Button {
                withAnimation(.snappy(duration: 0.22)) { showingSearch.toggle() }
                if !showingSearch { searchText = "" }
            } label: {
                Image(systemName: showingSearch ? "xmark" : "magnifyingglass")
                    .font(.system(size: 15, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(Metrics.adaptiveInk)
                    .frame(width: 40, height: 40)
                    .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel(showingSearch ? "Close search" : "Search episodes")

            Menu {
                overflowMenuContent
            } label: {
                Group {
                    if library.isRefreshing(podcast) {
                        ProgressView()
                    } else {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .bold))
                    }
                }
                .foregroundStyle(Metrics.adaptiveInk)
                .frame(width: 40, height: 40)
                .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel("More")
        }
    }

    @ViewBuilder
    private var overflowMenuContent: some View {
            // Grouped rather than listed.
                Button("Refresh Feed", systemImage: "arrow.clockwise") {
                    Task { await library.refresh(podcast) }
                }

                // The same switch as the sort menu's, one stored value behind both, so flipping it
                // in either shows in the other.
                Toggle(isOn: $hidePlayed) {
                    Label("Hide Played Episodes", systemImage: "eye.slash")
                }

                Divider()

                Menu("Add & Download", systemImage: "arrow.down.circle") {
                    Button("Download \(rules.episodesToKeep > 0 ? "Latest \(rules.episodesToKeep)" : "Latest 3")", systemImage: "arrow.down.circle") {
                        downloadLatest()
                    }

                    // Only when a season is actually picked. "This season" with
                    // no season chosen is the whole feed, which the button
                    // above already covers.
                    if scope == .all {
                        // Offered whether or not a season is chosen.
                        Button(season.map { "Download Season \($0)" } ?? "Download All Episodes",
                               systemImage: "arrow.down.circle.dotted") {
                            let pending = currentList.filter { !$0.isDownloaded }
                            if pending.count > Self.bulkWarningThreshold {
                                pendingBulkDownload = pending.count
                            } else {
                                downloadAllListed()
                            }
                        }

                        Button(season.map { "Add Season \($0)" } ?? "Add All Episodes",
                               systemImage: "plus.circle") {
                            for episode in currentList where !episode.isAdded {
                                library.setAdded(episode, true)
                            }
                        }
                    }

                    Button("Queue All Unplayed", systemImage: "text.badge.plus") {
                        for episode in sortedAll where !episode.isPlayed {
                            player.enqueue(episode)
                        }
                    }
                }

                // Both act on what is actually listed.
                Menu("Mark", systemImage: "checkmark.circle") {
                    Button(season.map { "Mark Season \($0) as Played" } ?? "Mark All as Played",
                           systemImage: "checkmark.circle") {
                        setPlayedOnListed(true)
                    }

                    Button(season.map { "Mark Season \($0) as Unplayed" } ?? "Mark All as Unplayed",
                           systemImage: "arrow.uturn.backward.circle") {
                        setPlayedOnListed(false)
                    }
                }

                Menu("Remove", systemImage: "minus.circle") {
                    Button("Remove All from Added", systemImage: "minus.circle", role: .destructive) {
                        Task { await library.clearShelf(of: podcast) }
                    }

                    Button("Delete All Downloads", systemImage: "trash.slash", role: .destructive) {
                        for episode in library.episodes(of: podcast) where episode.isDownloaded {
                            downloads.deleteFile(for: episode)
                        }
                    }
                }

                Divider()

                if let website = podcast.websiteURL, let url = URL(string: website) {
                    Link(destination: url) {
                        Label("Open Website", systemImage: "safari")
                    }
                }

                Button("Unfollow", systemImage: "trash", role: .destructive) {
                    // Leave before the show does.
                    let leaving = podcast
                    leave()
                    Task { @MainActor in library.unsubscribe(leaving) }
                }
    }

    // MARK: - Actions

    /// How many episodes follow into the queue when playing from the shelf.
    private static let queueDepthFromShelf = 5

    private func playFromTop() {
        guard let first = currentList.first(where: { !$0.isPlayed }) ?? currentList.first else { return }
        play(first)
    }

    /// Playing from a list, with the list deciding what follows.
    private func play(_ episode: Episode) {
        player.play(episode)
        guard scope == .shelf else { return }

        let following = currentList
            .drop { $0.id != episode.id }
            .dropFirst()
            .prefix(Self.queueDepthFromShelf)
        player.setUpNext(Array(following))
    }

    /// What a swipe means for a row: all of it.
    private func remove(_ episode: Episode) {
        if episode.isDownloaded {
            downloads.deleteFile(for: episode)
        }
        episode.setAdded(false)
        library.save()
        leaveShelfIfGone(episode)
    }

    /// Lets a row leave the shelf list now, with the others closing up around it.
    private func leaveShelfIfGone(_ episode: Episode) {
        guard scope == .shelf, !episode.isOnShelf else { return }
        if expandedEpisodeID == episode.id { expandedEpisodeID = nil }
        withAnimation(.snappy(duration: 0.32)) {
            currentList.removeAll { $0.id == episode.id }
        }
        refreshCounts()
    }

    private func downloadLatest() {
        let count = rules.episodesToKeep > 0 ? rules.episodesToKeep : 3
        let targets = library.episodes(of: podcast)
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(count)
        for episode in targets where !episode.isDownloaded {
            downloads.download(episode, allowCellular: settings?.allowCellularDownloads ?? false)
        }
    }

    // MARK: - Data

    /// Whether the feed has any episodes at all. Asked of the index rather than
    /// by building the sorted list, which the Play button was doing on every pass
    /// of the body just to decide whether to grey itself out.
    private var hasAnyEpisodes: Bool {
        let prefix = Episode.identity(feedURL: podcast.feedURL, guid: "")
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> { $0.id.starts(with: prefix) }
        )
        descriptor.fetchLimit = 1
        return ((try? context.fetchCount(descriptor)) ?? 0) > 0
    }

    /// Asked of the database rather than derived from `podcast.episodes`.
    private var shelfEpisodes: [Episode] {
        let prefix = Episode.identity(feedURL: podcast.feedURL, guid: "")
        let downloaded = DownloadStatus.downloaded.rawValue
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
            episode.id.starts(with: prefix)
                && (episode.downloadStatusRaw == downloaded
                    || episode.addedAt != nil
                    || episode.isInQueue)
        })

        var pool = (try? context.fetch(descriptor)) ?? []
        if let season {
            pool = pool.filter { $0.seasonNumber == season }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            pool = pool.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.summary.localizedCaseInsensitiveContains(query)
            }
        }
        return pool.sorted(by: rules.localSort)
    }

    /// Sorted by SQLite, not in Swift.
    private var sortedAll: [Episode] {
        let prefix = Episode.identity(feedURL: podcast.feedURL, guid: "")
        let hidingPlayed = hidePlayed
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> { $0.id.starts(with: prefix) && (!hidingPlayed || !$0.isPlayed) },
            sortBy: Self.sortDescriptors(for: rules.feedSort)
        )

        var pool = (try? context.fetch(descriptor)) ?? []
        if let season {
            pool = pool.filter { $0.seasonNumber == season }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            pool = pool.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.summary.localizedCaseInsensitiveContains(query)
            }
        }
        return pool
    }

    private static func sortDescriptors(for sort: EpisodeSort) -> [SortDescriptor<Episode>] {
        switch sort {
        case .newestFirst: [SortDescriptor(\.publishedAt, order: .reverse)]
        case .oldestFirst: [SortDescriptor(\.publishedAt, order: .forward)]
        case .titleAscending: [SortDescriptor(\.title, order: .forward)]
        case .titleDescending: [SortDescriptor(\.title, order: .reverse)]
        case .shortestFirst: [SortDescriptor(\.duration, order: .forward)]
        case .longestFirst: [SortDescriptor(\.duration, order: .reverse)]
        }
    }

    /// Derived once per change of input, not once per body evaluation.
    private var derivationKey: String {
        [requestKey, String(LibraryMetrics.shared.generation)].joined(separator: "|")
    }

    /// The part of the key the reader controls: which list, which season, what
    /// they typed, how it is sorted. A change here is a direct answer to something
    /// they just did, so it is rebuilt at once.
    private var requestKey: String {
        [
            String(didChooseScope),
            podcast.feedURL,
            String(describing: scope),
            season.map(String.init) ?? "-",
            searchText,
            String(describing: rules.localSort),
            String(describing: rules.feedSort),
            String(hidePlayed),
            String(settings?.showSeasonTabs ?? false),
            String(podcast.lastRefreshed?.timeIntervalSince1970 ?? 0)
        ].joined(separator: "|")
    }

    /// What the season tabs are derived from — which is far less than the list is.
    private var seasonsKey: String {
        [
            podcast.feedURL,
            // Scope belongs here now that the tabs describe the visible list: the
            // shelf and the full feed do not have the same seasons in them.
            String(describing: scope),
            String(settings?.showSeasonTabs ?? false),
            String(podcast.lastRefreshed?.timeIntervalSince1970 ?? 0),
            String(LibraryMetrics.shared.generation)
        ].joined(separator: "|")
    }

    /// Rebuilds the visible list, at once for anything the reader did and after a pause for
    /// anything the library did to itself.
    private func rebuildLists() async {
        // Nothing until the scope is settled.
        guard didChooseScope else { return }

        if requestKey != builtRequestKey {
            builtRequestKey = requestKey
            applyLists()
            return
        }

        // `.task(id:)` cancels and restarts on every key change, so a burst of
        // invalidations collapses into whichever one is still standing here.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        applyLists()
    }

    private func applyLists() {
#if DEBUG || PERF_LOGGING
        let next = Diagnostics.measure("podcast list rebuild (\(podcast.title))") {
            scope == .shelf ? shelfEpisodes : sortedAll
        }
#else
        let next = scope == .shelf ? shelfEpisodes : sortedAll
#endif
        // Only when it is genuinely different.
        if !next.elementsEqual(currentList, by: { $0.id == $1.id }) {
            currentList = next
        }
        refreshCounts()
    }

    /// `fetchCount` rather than `fetch`: SQLite answers both of these without
    /// building a single `Episode`, which is the whole point of asking here
    /// instead of in the view that displays them.
    private func refreshCounts() {
        let prefix = Episode.identity(feedURL: podcast.feedURL, guid: "")
        let downloaded = DownloadStatus.downloaded.rawValue

        let all = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { $0.id.starts(with: prefix) })
        feedCount = (try? context.fetchCount(all)) ?? 0

        let yours = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
            episode.id.starts(with: prefix)
                && (episode.downloadStatusRaw == downloaded
                    || episode.addedAt != nil
                    || episode.isInQueue)
        })
        shelfCount = (try? context.fetchCount(yours)) ?? 0
    }

    /// Marks every episode the page is currently showing, played or unplayed.
    ///
    /// `currentList` is the filtered list — a season when one is chosen, the
    /// whole feed when not — which is what somebody looking at a season means by
    /// "all".
    private func setPlayedOnListed(_ played: Bool) {
        for episode in currentList where episode.isPlayed != played {
            episode.markPlayed(played)
            library.recordState(of: episode)
        }
        library.save()
        // One sweep for the lot: `setPlayed` would run a retention pass per
        // episode. Only worth it when things became played — nothing is deleted
        // for being unplayed.
        if played { AutomationEngine.shared.runMaintenance() }
    }

    private func downloadAllListed() {
        for episode in currentList where !episode.isDownloaded {
            downloads.download(episode, allowCellular: settings?.allowCellularDownloads ?? false)
        }
    }

    private func rebuildSeasons() {
        seasons = derivedSeasons

        // Applied here rather than in `onAppear` because the seasons are not
        // known until the episodes have been read, and a filter set before the
        // list exists is cleared again by the check below.
        if let initialSeason, !didApplyInitialSeason, seasons.contains(initialSeason) {
            didApplyInitialSeason = true
            season = initialSeason
            // The whole feed, not the shelf: a season being offered to revisit is
            // one nothing has been downloaded from.
            scope = .all
            didChooseScope = true
        }

        // Switching to Downloaded & Added while filtered to a season the shelf has
        // none of would otherwise leave the list empty with a tab selected that
        // cannot be satisfied.
        if let season, !seasons.contains(season) {
            self.season = nil
        }
    }

    private var currentListLive: [Episode] {
        scope == .shelf ? shelfEpisodes : sortedAll
    }

    private var isSortOverridden: Bool {
        podcast.hasOverride(scope == .shelf ? .localSort : .feedSort)
    }

    // Picking the sort that is already on is not a change.
    private var shelfSortBinding: Binding<LocalEpisodeSort> {
        Binding(
            get: { rules.localSort },
            set: {
                guard $0 != rules.localSort else { return }
                podcast.overrideLocalSort = $0.rawValue
                library.save()
            }
        )
    }

    private var feedSortBinding: Binding<EpisodeSort> {
        Binding(
            get: { rules.feedSort },
            set: {
                guard $0 != rules.feedSort else { return }
                podcast.overrideFeedSort = $0.rawValue
                library.save()
            }
        )
    }
}
