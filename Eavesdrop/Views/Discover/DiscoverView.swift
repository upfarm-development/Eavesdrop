import SwiftData
import SwiftUI

struct DiscoverView: View {
    /// Changes each time the Search tab is re-tapped while already showing.
    var focusRequest: Int = 0
    /// Bumped by the root when this tab is tapped while already showing.
    var closePanelRequests: Int = 0
    /// True while the player holds the window's panel. Everything pushes then,
    /// and what the panel was showing moves across rather than being discarded.
    var playerTakesPanel: Bool = false
    /// Width the player's panel is taking out of the window, divider included.
    var reservedWidth: CGFloat = 0

    @Environment(\.windowSize) private var windowSize

    /// What the panel is showing, if anything.
    @State private var inspected: PodcastDestination?
    /// How tall the browsing half is, so its blank space can be made tappable.
    @State private var paneHeight: CGFloat = 0

    /// A show being shown in the stack only because the player has the column, and the depth the
    /// stack was at when it went there.
    @State private var handedOver: PodcastDestination?
    @State private var handedOverDepth = 0

    private var opensInPanel: Bool { SidePanelMetrics.fits(windowSize) && !playerTakesPanel }

    @Environment(LibraryStore.self) private var library
    @Query private var subscribed: [Podcast]

    @State private var searchText = ""
    @State private var results: [DirectoryPodcast] = []
    @State private var category: DirectoryCategory = .all
    @State private var showingAllCategories = false
    /// Kept per category *and* region, so flicking back to one you've already
    /// looked at is instant rather than another round trip.
    @State private var chartsByKey: [String: [DirectoryPodcast]] = [:]
    /// Which storefront's charts are on screen. Mirrors the stored override so the
    /// picker has something to bind to; the store is what the requests read.
    @State private var region: String = PodcastDirectory.storefront
    /// What the list is actually showing, which is not always what the current
    /// category has cached — see `loadCharts`.
    @State private var displayedCharts: [DirectoryPodcast] = []
    @State private var isSearching = false
    @State private var isLoadingCharts = false
    /// Why the chart list is empty, when it is empty because something failed.
    @State private var chartsFailure: ChartsFailure?
    @State private var errorText: String?
    @State private var preview: DirectoryPodcast?
    @State private var showingAddByURL = false
    @State private var path = NavigationPath()
    @FocusState private var searchFocused: Bool

    @Environment(\.modelContext) private var context

    /// Opens the show at the season the card was offering, so what the card
    /// promised is what the page shows.
    private func openCatchUp(_ card: CatchUpPicker.Card) {
        let feed = card.feedURL
        let descriptor = FetchDescriptor<Podcast>(predicate: #Predicate { $0.feedURL == feed })
        guard let podcast = try? context.fetch(descriptor).first else { return }
        // Deliberately not marked as played here. Opening a card is interest, not
        // listening, and marking it stood the season down for a month — so two
        // taps left one card in the carousel and the loop repeated it.
        show(PodcastDestination(podcast: podcast, season: card.season))
    }

    /// Beside the carousel where there is room, over it where there is not.
    private func show(_ destination: PodcastDestination) {
        if opensInPanel {
            inspected = destination
            return
        }
        // Pushed.
        if playerTakesPanel, SidePanelMetrics.fits(windowSize) {
            handedOver = destination
            handedOverDepth = path.count
        }
        path.append(destination)
    }

    private var subscribedFeeds: Set<String> {
        Set(subscribed.map { LibraryStore.normalize($0.feedURL) })
    }

    /// Tapping a result you already follow should land on that podcast's own page,
    /// not on a card inviting you to subscribe to something you've already got.
    private func open(_ item: DirectoryPodcast) {
        let feed = LibraryStore.normalize(item.feedURL)
        if let existing = subscribed.first(where: { LibraryStore.normalize($0.feedURL) == feed }) {
            show(PodcastDestination(podcast: existing, season: nil))
        } else {
            preview = item
        }
    }

    var body: some View {
        // Built once here and threaded down, rather than recomputed by each row.
        SidePanelLayout(isOpen: inspected != nil, reservedWidth: reservedWidth) {
            discoverStack
        } panel: {
            if let inspected {
                DiscoverPanel(destination: inspected, onClose: { self.inspected = nil })
                    .id(inspected)
            }
        }
    }

    private var discoverStack: some View {
        // Resolved once for the whole list rather than per row.
        let followed = subscribedFeeds

        return NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    header

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .padding(14)
                            .glassEffect(.regular, in: .rect(cornerRadius: Metrics.cardRadius))
                    }

                    if trimmedQuery.isEmpty {
                        // The second of the two placements being compared: the
                        // same cards, smaller, met on the way past rather than
                        // opened on purpose.
                        CatchUpStrip { card in openCatchUp(card) }
                            // Out past the page's gutters: the cards run to the
                            // edges so the ones either side can show.
                            .padding(.horizontal, -Metrics.gutter)

                        categoryBar
                        chartsSection(followed: followed)
                    } else {
                        resultsSection(followed: followed)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, 8)
                .padding(.bottom, 28)
                // Fills the pane while a panel is open, so the empty space under a short list
                // dismisses like the rest of it.
                .frame(
                    minHeight: opensInPanel ? max(0, paneHeight - 36) : nil,
                    alignment: .top
                )
                .dismissesPanel(when: inspected != nil) { inspected = nil }
            }
            .background { AmbientBackground(softTint: Color(hex: 0xe9d6d2)) }
            .reportsScrollToDock()
            .scrollsToTop(on: .search)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .onGeometryChange(for: CGSize.self) { $0.size } action: {
                windowWidth = $0.width
                paneHeight = $0.height
            }
            .interactivePopEnabled()
            .navigationBarTitleDisplayMode(.inline)
            // The bar itself stays — `.searchable` needs a navigation bar to
            // host its field in — but with nothing of its own to say: the big
            // title inside now carries that, the way every other tab does.
            .searchable(text: $searchText, prompt: "Podcasts, hosts, topics")
            .searchFocused($searchFocused)
            .onChange(of: focusRequest) { _, _ in
                // Pop back to the list first: focusing a field under a pushed
                // podcast page would put the keyboard up behind it.
                path = NavigationPath()
                searchFocused = true
            }
            .onDisappear {
                // Leaving collapses the cluster, so Discover always opens in the
                // compact state rather than however it was left days ago.
                showingAllCategories = false
            }
            .task(id: searchText) { await runSearch() }
            .task(id: chartsKey) { await loadCharts() }
            .navigationDestination(for: Podcast.self) { PodcastDetailView(podcast: $0) }
            .navigationDestination(for: PodcastDestination.self) {
                PodcastDetailView(podcast: $0.podcast, initialSeason: $0.season)
            }
            .onChange(of: closePanelRequests) { inspected = nil }
            // The player wants the column. What was in the panel moves into this
            // tab's own stack rather than vanishing — the same bargain the other
            // three make.
            .onChange(of: playerTakesPanel) { _, taken in
                if taken {
                    // The player wants the column: what the panel was showing
                    // moves across rather than being thrown away.
                    if let inspected {
                        handedOver = inspected
                        handedOverDepth = path.count
                        path.append(inspected)
                        self.inspected = nil
                    }
                } else if let returning = handedOver {
                    // And back again.
                    guard path.count == handedOverDepth + 1 else {
                        handedOver = nil
                        return
                    }
                    path.removeLast()
                    inspected = returning
                    handedOver = nil
                }
            }
            .sheet(item: $preview) { item in
                DirectoryPreviewSheet(item: item)
            }
            .sheet(isPresented: $showingAddByURL) {
                AddByURLSheet()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .lastTextBaseline) {
            Text("Discover")
                .font(.system(size: 34, weight: .heavy))
                .tracking(-0.68)
            Spacer(minLength: 12)
            Button {
                showingAddByURL = true
            } label: {
                HStack(spacing: 4) {
                    Text("+")
                        .font(.system(size: 18, weight: .semibold))
                        .offset(y: -1)
                    Text("Add by URL")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(Color.appAccent)
                .frame(height: 40)
                .padding(.horizontal, 16)
                .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel("Add by URL")
        }
    }

    // MARK: - Sections

    /// A single scrolling row rather than a menu or tabs: the whole point is that switching
    /// category costs one tap and never moves the list out of view.
    @ViewBuilder
    private var categoryBar: some View {
        if showingAllCategories || showsEveryCategory {
            // Expanded, or a window wide enough that everything fits: wrap them.
            FlowLayout(spacing: 8) {
                ForEach(visibleCategories) { option in
                    chip(option.label, isSelected: option == category) {
                        withAnimation(.snappy(duration: 0.2)) { category = option }
                    }
                }

                if !showsEveryCategory {
                    chip("Less", isSelected: false, isControl: true) {
                        withAnimation(.snappy(duration: 0.25)) { showingAllCategories = false }
                    }
                }
            }
        } else {
            // One row, scrolled sideways, with More held on the right.
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(visibleCategories) { option in
                            chip(option.label, isSelected: option == category) {
                                withAnimation(.snappy(duration: 0.2)) { category = option }
                            }
                        }
                    }
                    .padding(.leading, Metrics.gutter)
                    // So the last chip clears the button rather than sliding
                    // under it at rest.
                    .padding(.trailing, 4)
                }
                .scrollIndicators(.hidden)
                // Fades the chips out as they reach More, rather than cutting
                // them off against it.
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.92),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }

                chip("More", isSelected: false, isControl: true) {
                    withAnimation(.snappy(duration: 0.25)) { showingAllCategories = true }
                }
                .padding(.trailing, Metrics.gutter)
            }
            .padding(.horizontal, -Metrics.gutter)
        }
    }

    /// Collapsed shows the popular set, plus whatever is selected — picking Music and collapsing
    /// shouldn't hide which filter is actually on.
    private var visibleCategories: [DirectoryCategory] {
        // A wide window shows the lot. The collapse exists because twenty chips
        // wrap to six rows on a phone and push the list off the screen; at this
        // width they are two rows and there is nothing to protect.
        guard !showingAllCategories, !showsEveryCategory else { return DirectoryCategory.allCases }

        var shown = DirectoryCategory.popular
        if !shown.contains(category) { shown.append(category) }
        return shown
    }

    private var showsEveryCategory: Bool { windowWidth > 700 }

    @State private var windowWidth: CGFloat = 390

    private func chip(
        _ label: String,
        isSelected: Bool,
        isControl: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                // Laid out at the selected weight whether or not it is selected, with the real
                // label drawn on top.
                Text(label)
                    .font(.footnote.weight(.semibold))
                    .hidden()
                    .overlay {
                        Text(label)
                            .font(.footnote.weight(isSelected ? .semibold : .regular))
                            .fixedSize()
                    }
                if isControl {
                    Image(systemName: showingAllCategories ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                }
            }
            .foregroundStyle(chipInk(isSelected: isSelected, isControl: isControl))
            .padding(.horizontal, 12)
            .frame(height: Self.chipHeight)
            .background {
                if isSelected {
                    Capsule().fill(Color.appAccent)
                } else if isControl {
                    Capsule().strokeBorder(Color.appAccent.opacity(0.35), lineWidth: 1)
                } else {
                    Capsule().fill(.thinMaterial)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func chipInk(isSelected: Bool, isControl: Bool) -> Color {
        if isSelected { return .white }
        return isControl ? .appAccent : .primary
    }

    private static let chipHeight: CGFloat = 30

    /// Above and below each row, so the gap between two shows is twice this.
    private static let rowSpacing: CGFloat = 5

    private func chartsSection(followed: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Top Shows", subtitle: chartsSubtitle) {
                HStack(spacing: 10) {
                    // Shown, not announced.
                    ProgressView()
                        .controlSize(.small)
                        .opacity(isLoadingCharts ? 1 : 0)
                        .accessibilityHidden(true)
                    regionMenu
                }
            }

            if charts.isEmpty && !isLoadingCharts {
                if chartsFailure == .offline {
                    // Said plainly, because the remedy is the reader's to apply and nothing else on
                    // this screen explains itself.
                    EmptyStateView(
                        symbol: "wifi.slash",
                        title: "No internet connection",
                        message: "The charts are fetched fresh and need a connection. Everything already in your library still plays.",
                        actionTitle: "Try Again",
                        action: { Task { await loadCharts() } }
                    )
                    .frame(maxWidth: .infinity)
                } else {
                    EmptyStateView(
                        symbol: "chart.bar",
                        title: "Charts unavailable",
                        message: "Search for a show by name, or add a feed URL directly.",
                        actionTitle: "Add by RSS URL",
                        action: { showingAddByURL = true }
                    )
                    .frame(maxWidth: .infinity)
                }
            }

            // Rows keep their own tighter rhythm; the 14pt above belongs between the header and the
            // list, not between every show.
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 360), spacing: 24, alignment: .top)],
                spacing: 0
            ) {
                ForEach(Array(charts.enumerated()), id: \.element.id) { index, item in
                    VStack(spacing: 0) {
                        DirectoryRow(
                            item: item,
                            rank: index + 1,
                            isSubscribed: followed.contains(LibraryStore.normalize(item.feedURL)),
                            onOpen: { open(item) },
                            onFollow: { await follow(item) }
                        )
                        .padding(.vertical, Self.rowSpacing)

                        // Kept for the single-column case, which is every phone.
                        // The grid gives columns their own geography; one column
                        // is a list, and a list here has always had rules.
                        if !showsEveryCategory, item.id != charts.last?.id {
                            Divider().opacity(0.3)
                        }
                    }
                }
            }
            // One identity per category and region, so a new chart replaces the old one instead of
            // being matched against it row by row.
            .id(chartsKey)
            // Says the rows below are the outgoing category while the next one is
            // fetched, without moving anything.
            .opacity(isLoadingCharts && !charts.isEmpty ? 0.5 : 1)
            .animation(.easeInOut(duration: 0.18), value: isLoadingCharts)
        }
    }

    private func resultsSection(followed: Set<String>) -> some View {
        let ordered = hits(followed: followed)

        return VStack(alignment: .leading, spacing: 14) {
            SectionHeader(
                isSearching ? "Searching…" : "\(ordered.count) result\(ordered.count == 1 ? "" : "s")",
                subtitle: "for “\(trimmedQuery)”"
            ) {
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
            }

            if ordered.isEmpty && !isSearching {
                EmptyStateView(
                    symbol: "magnifyingglass",
                    title: "Nothing found",
                    message: "Try a different spelling, or paste the show's RSS feed instead.",
                    actionTitle: "Add by RSS URL",
                    action: { showingAddByURL = true }
                )
                .frame(maxWidth: .infinity)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 360), spacing: 24, alignment: .top)],
                spacing: 0
            ) {
                // Keyed by feed URL, not by Apple's identifier: library matches have no Apple
                // identifier to be keyed by, and the feed URL is what this app treats as a
                // podcast's identity everywhere else.
                ForEach(ordered, id: \.feedURL) { item in
                    // Row and rule in one cell. Loose in the grid the dividers
                    // became cells of their own, taking a column each.
                    VStack(spacing: 0) {
                        DirectoryRow(
                            item: item,
                            rank: nil,
                            isSubscribed: followed.contains(LibraryStore.normalize(item.feedURL)),
                            onOpen: { open(item) },
                            onFollow: { await follow(item) }
                        )
                        .padding(.vertical, Self.rowSpacing)

                        if !showsEveryCategory, item.feedURL != ordered.last?.feedURL {
                            Divider().opacity(0.3)
                        }
                    }
                }
            }
        }
    }

    /// What a search actually turns up: the library first, then the directory.
    private func hits(followed: Set<String>) -> [DirectoryPodcast] {
        let fromLibrary = libraryMatches(trimmedQuery)
        let directory = results.filter { followed.contains(LibraryStore.normalize($0.feedURL)) }
            + results.filter { !followed.contains(LibraryStore.normalize($0.feedURL)) }

        var seen = Set<String>()
        return (fromLibrary + directory).filter { seen.insert(LibraryStore.normalize($0.feedURL)).inserted }
    }

    private func libraryMatches(_ query: String) -> [DirectoryPodcast] {
        LibrarySearch.matches(query, in: subscribed).map(DirectoryPodcast.init(library:))
    }

    /// Browsing another country's charts, for anyone who listens across languages
    /// or is about to move. Confined to Discover: it changes what this screen
    /// shows and nothing else about the app.
    private var regionMenu: some View {
        Menu {
            Picker("Region", selection: regionBinding) {
                Text("Device Region").tag(String?.none)
                ForEach(DirectoryRegion.all(including: PodcastDirectory.deviceStorefront)) { entry in
                    Text(entry.name).tag(String?.some(entry.code))
                }
            }
        } label: {
            Image(systemName: "globe")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.appAccent)
                .frame(width: 30, height: 30)
                .softTintCard(opacity: 0.55, radius: 15)
        }
        .accessibilityLabel("Region: \(DirectoryRegion(code: region).name)")
    }

    private var regionBinding: Binding<String?> {
        Binding(
            get: { PodcastDirectory.storefrontOverride },
            set: { chosen in
                PodcastDirectory.storefrontOverride = chosen
                // Charts are cached per region, so nothing needs discarding; the
                // key changes and `.task` fetches the ones for the new storefront.
                region = PodcastDirectory.storefront
                // Search is storefront-scoped too, so an open query is now stale.
                results = []
            }
        )
    }

    // MARK: - Work

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runSearch() async {
        let query = trimmedQuery
        guard !query.isEmpty else {
            results = []
            isSearching = false
            return
        }

        // Debounce keystrokes; the task is cancelled and restarted as the user types.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }

        isSearching = true
        errorText = nil
        defer { isSearching = false }

        do {
            let found = try await PodcastDirectory.search(term: query)
            guard !Task.isCancelled else { return }
            results = found
        } catch {
            guard !Task.isCancelled else { return }
            // The same distinction the charts make, for the same reason: one of
            // these is the reader's to fix and the other is not.
            errorText = Self.isOffline(error)
                ? "No internet connection. Search needs one; your library doesn't."
                : "Search failed: \(error.localizedDescription)"
            results = []
        }
    }

    private var chartsSubtitle: String {
        let place = DirectoryRegion(code: region).name
        return category == .all ? "Trending in \(place)" : "\(category.label) in \(place)"
    }

    private var chartsKey: String { "\(region)|\(category.rawValue)" }

    private var charts: [DirectoryPodcast] { displayedCharts }

    /// Loads the chart for the current category, and only then puts it on screen.
    private enum ChartsFailure {
        case offline
        case unavailable
    }

    private func loadCharts() async {
        let key = chartsKey

        // Already fetched: swap immediately and without animation, so returning to
        // a category you have seen stays instant.
        if let cached = chartsByKey[key] {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                displayedCharts = cached
                chartsFailure = nil
            }
            return
        }

        isLoadingCharts = true
        defer { isLoadingCharts = false }

        do {
            let found = try await PodcastDirectory.topCharts(category: category)
            // The row may have moved on while this was in flight.
            guard !Task.isCancelled, chartsKey == key else { return }
            chartsByKey[key] = found
            chartsFailure = nil
            withAnimation(.easeInOut(duration: 0.18)) { displayedCharts = found }
        } catch {
            guard !Task.isCancelled, chartsKey == key else { return }
            // Deliberately not written to `chartsByKey`.
            chartsFailure = Self.isOffline(error) ? .offline : .unavailable
            withAnimation(.easeInOut(duration: 0.18)) { displayedCharts = [] }
        }
    }

    /// Whether the device had no way to reach the network, as against the directory being reachable
    /// and unhappy.
    private static func isOffline(_ error: Error) -> Bool {
        switch (error as NSError).code {
        case NSURLErrorNotConnectedToInternet,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorDataNotAllowed,
             NSURLErrorInternationalRoamingOff:
            true
        default:
            false
        }
    }

    private func follow(_ item: DirectoryPodcast) async {
        do {
            let podcast = try await library.subscribe(to: item)
            library.requestSetup(for: podcast)
        } catch {
            errorText = "Couldn't follow \(item.title): \(error.localizedDescription)"
        }
    }
}

// MARK: - Row

struct DirectoryRow: View {
    var item: DirectoryPodcast
    var rank: Int?
    var isSubscribed: Bool
    var onOpen: () -> Void
    var onFollow: () async -> Void

    @Environment(LibraryStore.self) private var library

    @State private var isWorking = false

    /// The setup sheet for this show is on screen.
    private var isAwaitingSetup: Bool {
        guard let pending = library.pendingSetupPodcast else { return false }
        return LibraryStore.normalize(pending.feedURL) == LibraryStore.normalize(item.feedURL)
    }

    var body: some View {
        HStack(spacing: 12) {
            if let rank {
                Text("\(rank)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            }

            Button(action: onOpen) {
                HStack(spacing: 12) {
                    ArtworkView(url: item.artworkImageURL, cornerRadius: 10, maxPixelSize: ArtworkCache.rowPixels)
                        .frame(width: 58, height: 58)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(item.author)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if let genre = item.genres.first {
                                Text(genre)
                            }
                            if item.episodeCount > 0 {
                                Text("· \(item.episodeCount) episodes")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            // `isWorking` has to be part of this, not just the branch below.
            if isSubscribed, !isWorking, !isAwaitingSetup {
                // Not a button: the whole row already opens the podcast, and a
                // disabled tick read as "maybe tappable, maybe not".
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("In library")
                        .fixedSize()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.appAccent)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("In your library. Opens \(item.title).")
            } else {
                Button {
                    guard !isWorking else { return }
                    isWorking = true
                    Task {
                        await onFollow()
                        isWorking = false
                    }
                } label: {
                    Group {
                        if isWorking || isAwaitingSetup {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "plus")
                                .font(.footnote.weight(.bold))
                        }
                    }
                    .frame(width: 34, height: 30)
                }
                .buttonStyle(.glass)
                .disabled(isWorking || isAwaitingSetup)
                .accessibilityLabel("Follow \(item.title)")
            }
        }
        .padding(.vertical, 6)
        .animation(.snappy(duration: 0.2), value: isAwaitingSetup)
        .animation(.snappy(duration: 0.2), value: isWorking)
    }
}


extension DirectoryPodcast {
    /// A subscribed podcast dressed as a directory entry, so a local match can use the very same
    /// row as everything else in the results — including the "In library ›" affordance, which is
    /// exactly what it should say.
    init(library podcast: Podcast) {
        self.init(
            id: 0,
            title: podcast.title,
            author: podcast.displayAuthor,
            feedURL: podcast.feedURL,
            artworkURL: podcast.artworkURL,
            genres: podcast.categories,
            episodeCount: 0,
            releaseDate: podcast.latestEpisodeDate
        )
    }
}

/// A show plus the season to open it at.
struct PodcastDestination: Hashable {
    var podcast: Podcast
    var season: Int?
}

/// Discover's side panel: one show, with its own stack so an episode opened from
/// it lands inside the panel and the browsing behind it stays put.
private struct DiscoverPanel: View {
    var destination: PodcastDestination
    /// Shuts the panel, for a view at its root that has asked to leave.
    var onClose: () -> Void

    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            // Handed only to the root — see `InspectorPanel`.
            PodcastDetailView(podcast: destination.podcast, initialSeason: destination.season, onClosePanel: onClose)
                // The panel is its own navigation stack, so the swipe-back has to be
                // claimed here too — without it a show pushed inside a panel can only be
                // left by its chevron.
                .interactivePopEnabled()
                .navigationDestination(for: Podcast.self) { PodcastDetailView(podcast: $0) }
                .navigationDestination(for: Episode.self) { EpisodeDetailView(episode: $0) }
        }
        // Tells anything shared that it is inside a panel and should push within
        // it — without this a show opened from here resolves against the browsing
        // stack and takes the whole tab.
        .environment(\.panelOpenPodcast) { podcast in
            path.append(podcast)
        }
    }
}
