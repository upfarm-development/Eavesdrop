import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum LibrarySort: String, CaseIterable, Identifiable {
    case title
    case recentlyAdded
    case recentlyUpdated
    case unplayed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: "Title"
        case .recentlyAdded: "Recently added"
        case .recentlyUpdated: "Recently updated"
        // Named for what it counts.
        case .unplayed: "Most to listen to"
        }
    }
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(\.selectedTab) private var selectedTab

    @Query(sort: \Podcast.title) private var podcasts: [Podcast]
    @Query(sort: [SortDescriptor(\Folder.name, comparator: .localizedStandard)])
    private var folders: [Folder]

    /// Podcasts to pre-tick when the folder editor opens. All that remains of the
    /// multi-select mode, whose only entry point was removed from the toolbar.
    @State private var folderEditorSeed: Set<String> = []
    /// Kept across launches, and shared with the car.
    @AppStorage("librarySort") private var librarySort: LibrarySort = .title
    @State private var showingFolderEditor = false
    @State private var showingSmartFolders = false
    @State private var showingDissolveFolders = false
    @State private var showingAddByURL = false
    @State private var showingSettings = false
    @State private var showingStats = false
    @State private var folderBeingEdited: Folder?
    @State private var isPickingOPML = false
    @State private var showingTransfers = false
    @State private var showingReorderHome = false
    /// What the wide window's side panel is showing, if anything.
    enum Inspected: Hashable {
        case podcast(Podcast)
        case folder(Folder)
    }

    @State private var inspected: Inspected?
    /// Shows opened *inside* the panel, in the order they were opened.
    @State private var panelTrail: [Podcast] = []
    /// What was handed to the library's stack, so it can be handed back.
    @State private var handedOver: [Inspected] = []
    /// How deep the library's stack was before the hand-over, so the return trip
    /// knows which entries are its own.
    @State private var baseDepth = 0
    /// A trail for the panel to re-enter when it comes back.
    @State private var pendingTrail: [Podcast] = []
    /// Owned by `RootView` rather than here, so the player can push a podcast onto
    /// it: "Go to Podcast" has to leave the player and land on the real page, and
    /// a stack private to this view cannot be reached from a full-screen cover.
    @Binding var path: NavigationPath
    /// Bumped by the root when the player takes a panel of its own.
    var closePanelRequests: Int = 0
    /// True while the player holds the window's panel. Everything pushes then,
    /// the way the phone navigates, because two panels never fit — and what the
    /// panel was showing moves across rather than being thrown away.
    var playerTakesPanel: Bool = false
    private var allowsPanel: Bool { !playerTakesPanel }
    /// Width the player's panel is taking out of the window, divider included.
    /// Zero everywhere else.
    var reservedWidth: CGFloat = 0

    @Environment(OPMLImportCoordinator.self) private var importer
    @Environment(SyncCoordinator.self) private var sync

    /// Ticks once a second while the restore screen is up, so the decision
    /// between "hasn't answered yet" and "had nothing" can be made against the
    /// clock.
    @State private var restoreTick = 0

    private var layout: LibraryLayout {
        settings?.libraryLayout ?? .artwork
    }

    var body: some View {
        // The panel is a column of this view's own, not `.inspector`.
        HStack(spacing: 0) {
            libraryStack
                .frame(maxWidth: .infinity)
                // Pinned to its final width the instant a panel opens, and that change is
                // explicitly not animated.
                .frame(width: inspected != nil ? paneWidth : nil)
                .animation(nil, value: paneWidth)

            if let inspected {
                // A rule of exactly one point: `paneWidth` subtracts it, and a
                // Divider's own width is a system detail this cannot assume.
                Rectangle()
                    .fill(.separator)
                    .frame(width: 1)
                    .ignoresSafeArea()

                InspectorPanel(
                    inspected: inspected,
                    initialTrail: pendingTrail,
                    onClose: { self.inspected = nil }
                ) { podcast in
                    // Remembered so it can be carried across when the player takes the panel.
                    panelTrail.append(podcast)
                }
                    .id(inspected)
                    .frame(width: panelWidth)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.28), value: inspected == nil)
    }

    /// Shared with Latest and Playlists, so the three panels are one width.
    private var panelWidth: CGFloat { SidePanelMetrics.width(in: windowSize) }

    private var libraryStack: some View {
        NavigationStack(path: $path) {
            Group {
                if podcasts.isEmpty {
                    emptyLibrary
                } else {
                    content
                }
            }
            .background {
                AmbientBackground(softTint: Color(hex: 0xe0e6ee))
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { paneSize = $0 }
            .onChange(of: closePanelRequests) { dismissPanel() }
            .onChange(of: playerTakesPanel) { _, taken in
                if taken { handOverPanel() } else { takeBackPanel() }
            }
            // A new subject means the trail behind the old one is finished with.
            .onChange(of: inspected) { _, new in if new == nil { panelTrail = [] } }
            // No system navigation bar: the big title and its "···" live in the
            // content itself now, the way every other redesigned screen does.
            .interactivePopEnabled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            // Both destinations above the inspector, deliberately.
            .navigationDestination(for: Podcast.self) { PodcastDetailView(podcast: $0) }
            .navigationDestination(for: Folder.self) { FolderDetailView(folder: $0) }
            .navigationDestination(for: PodcastDestination.self) {
                PodcastDetailView(podcast: $0.podcast, initialSeason: $0.season)
            }
            // Explicit pull-to-refresh ignores the staleness window.
            .refreshable {
                Task { await library.refreshAllDetached(force: true, announce: true) }
                // Long enough to read as "the pull registered", short enough that
                // nothing is held out of place.
                try? await Task.sleep(for: .milliseconds(700))
            }
            .sheet(isPresented: $showingTransfers) {
                TransfersSheet()
            }
            .sheet(isPresented: $showingSmartFolders) {
                SmartFoldersSheet()
            }
            .sheet(isPresented: $showingDissolveFolders) {
                DissolveFoldersSheet()
            }
            .sheet(isPresented: $showingFolderEditor) {
                FolderEditorSheet(folder: nil, preselected: seededPodcasts) { _ in
                    folderEditorSeed.removeAll()
                }
            }
            .sheet(item: $folderBeingEdited) { folder in
                FolderEditorSheet(folder: folder, preselected: []) { _ in }
            }
            .sheet(isPresented: $showingAddByURL) {
                AddByURLSheet()
            }
            .sheet(isPresented: $showingSettings) {
                GlobalSettingsView()
            }
            .sheet(isPresented: $showingStats) {
                ListeningStatsView()
            }
            .sheet(isPresented: $showingReorderHome) {
                ReorderHomeSheet()
            }
            .fileImporter(
                isPresented: $isPickingOPML,
                allowedContentTypes: UTType.opmlImportTypes,
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    importer.start(url: url, library: library, recreateFolders: true)
                }
            }
        }
    }

    // MARK: - Content

    /// How a wide window arranges pins, folders and the rest.
    enum WideArrangement: String, CaseIterable, Identifiable {
        case pinsBesideFolders
        case pinsAboveSplit
        case foldersAboveSplit

        var id: String { rawValue }

        var label: String {
            switch self {
            case .pinsBesideFolders: "Pins beside Folders"
            case .pinsAboveSplit: "Pins on top"
            case .foldersAboveSplit: "Folders on top"
            }
        }

        var detail: String {
            switch self {
            case .pinsBesideFolders: "All Podcasts runs full width below"
            case .pinsAboveSplit: "Folders split with the podcasts"
            case .foldersAboveSplit: "Pins split with the podcasts"
            }
        }

        /// The two sections this arrangement stands side by side. Everything
        /// else runs full width, in the order Home is set to.
        var pair: Set<HomeSection> {
            switch self {
            case .pinsBesideFolders: [.pinned, .folders]
            case .pinsAboveSplit: [.folders, .podcasts]
            case .foldersAboveSplit: [.pinned, .podcasts]
            }
        }

        /// The rows a wide window draws, top to bottom: one section each, except the single row
        /// holding this arrangement's pair.
        func bands(for order: [HomeSection]) -> [[HomeSection]] {
            let paired = pair
            guard let anchor = order.lastIndex(where: { paired.contains($0) }) else {
                return order.map { [$0] }
            }
            let members = order.filter { paired.contains($0) }
            return order.enumerated().compactMap { index, band in
                if index == anchor { return members }
                return paired.contains(band) ? nil : [band]
            }
        }
    }

    @AppStorage("wideHomeArrangement")
    private var wideArrangementRaw = WideArrangement.pinsBesideFolders.rawValue

    private var wideArrangement: WideArrangement {
        WideArrangement(rawValue: wideArrangementRaw) ?? .pinsBesideFolders
    }

    /// Whether *this pane* is wide enough for side-by-side sections and a side panel, as opposed to
    /// whether the device is.
    private var isWide: Bool { paneWidth > 700 }

    /// Whether the app has a wide window at all, whatever this pane has left.
    private var isWideWindow: Bool { SidePanelMetrics.fits(windowSize) }

    /// The home indicator's height on this device: 34 on a Face ID iPhone, 0 on
    /// one with a button. Read off the window because this view sits inside a tab
    /// whose scroll view is not told about it.
    private static var homeIndicatorInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .safeAreaInsets.bottom ?? 0
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                header

                if isWide {
                    wideBands
                } else {
                    // Drawn in whatever order Home is configured for; empty bands
                    // are skipped so a section you aren't using never costs any
                    // space.
                    ForEach(sectionOrder) { band in
                        switch band {
                        case .continueListening:
                            if settings?.showContinueListening ?? true {
                                ContinueListeningRow(openPodcast: open)
                            }
                        case .pinned:
                            if !pinned.isEmpty {
                                section(title: "Pinned", symbol: "pin.fill", podcasts: pinned)
                            }
                        case .folders:
                            if !visibleFolders.isEmpty {
                                foldersSection
                            }
                        case .podcasts:
                            if !loose.isEmpty {
                                section(
                                    title: pinned.isEmpty && visibleFolders.isEmpty ? "All Podcasts" : "Podcasts",
                                    symbol: nil,
                                    podcasts: loose,
                                    showsSort: true
                                )
                            }
                        }
                    }
                }

            }
            .padding(.horizontal, Metrics.gutter)
            // Room for the dock *and* the home indicator beneath it.
            .padding(.bottom, 24 + (isWide ? 0 : Self.homeIndicatorInset))
            // Fills the pane while a panel is open, so the empty space under a
            // short library dismisses like the rest of it.
            .frame(minHeight: isWide ? max(0, paneSize.height - 32) : nil, alignment: .top)
            .dismissesPanel(when: inspected != nil) { inspected = nil }
        }
        .reportsScrollToDock()
        .scrollsToTop(on: .library)
        .scrollEdgeEffectStyle(.soft, for: .top)
        // The restore screen goes as soon as the shows land, but their episodes are still being
        // fetched — a hundred feeds takes a couple of minutes.
        .overlay(alignment: .top) {
            if library.refreshTotal > 0, library.refreshIsAnnounced {
                // In the title row, between "Home" and the ··· — narrowed to the gap they leave, so
                // it covers neither.
                fetchingEpisodesBanner
                    .padding(.leading, Metrics.gutter + 91 + 10)
                    .padding(.trailing, Metrics.gutter + 40 + 10)
                    .frame(height: 44)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
        .animation(.snappy(duration: 0.25), value: library.refreshTotal > 0 && library.refreshIsAnnounced)
    }

    /// The wide window's bands, in whichever of the three arrangements is set — and in whichever
    /// order Home is configured for.
    @ViewBuilder
    private var wideBands: some View {
        // Which rows, in which order, is `WideArrangement.bands(for:)` — see
        // there for why the pair anchors where it does. This only draws them.
        let rows = wideArrangement.bands(for: sectionOrder)

        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            if row.count > 1 {
                HStack(alignment: .top, spacing: 28) {
                    ForEach(row, id: \.self) { member in
                        wideBand(member, widthShare: 0.5)
                    }
                }
            } else if let only = row.first {
                wideBand(only, widthShare: 1)
            }
        }
    }

    /// One band at the width it has been given. Empty ones draw nothing, so a
    /// split whose other half is empty is a single full-width column of the one
    /// that isn't — `widthShare` only ever affects how many tiles fit per row.
    @ViewBuilder
    private func wideBand(_ band: HomeSection, widthShare: CGFloat) -> some View {
        switch band {
        case .continueListening:
            if settings?.showContinueListening ?? true {
                ContinueListeningRow(openPodcast: open)
            }
        case .pinned:
            if !pinned.isEmpty {
                section(title: "Pinned", symbol: "pin.fill", podcasts: pinned, widthShare: widthShare)
            }
        case .folders:
            if !visibleFolders.isEmpty {
                foldersSection(widthShare: widthShare)
            }
        case .podcasts:
            if !loose.isEmpty {
                section(
                    // The same heuristic the phone uses.
                    title: pinned.isEmpty && visibleFolders.isEmpty ? "All Podcasts" : "Podcasts",
                    symbol: nil,
                    podcasts: loose,
                    showsSort: true,
                    widthShare: widthShare
                )
            }
        }
    }

    /// Quiet, inline, and dismisses itself: this is progress, not a problem.
    private var fetchingEpisodesBanner: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)

            VStack(alignment: .leading, spacing: 1) {
                Text("Fetching episodes")
                    .font(.footnote.weight(.semibold))
                Text("\(library.refreshCompleted) of \(library.refreshTotal) shows")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .softTintCard()
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var sectionOrder: [HomeSection] {
        settings?.homeSections ?? HomeSection.allCases
    }

    @ViewBuilder
    private func section(
        title: String,
        symbol: String?,
        podcasts items: [Podcast],
        showsSort: Bool = false,
        // The share of the window this section is standing in. A split half
        // computing its columns from the full width would draw twice as many,
        // half as big.
        widthShare: CGFloat = 1
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Text("\(items.count)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                if showsSort {
                    sortMenu
                        .padding(.leading, 2)
                }
            }

            if layout.isGrid {
                LazyVGrid(columns: gridColumns(share: widthShare), spacing: rowSpacing) {
                    ForEach(items) { podcast in
                        podcastCell(podcast) {
                            PodcastGridTile(
                                podcast: podcast,
                                showsUnplayedBadge: showsUnplayedBadge,
                                columnCount: columnCount,
                                showsLabels: layout.showsLabels
                            )
                        }
                    }
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(items) { podcast in
                        podcastCell(podcast) {
                            PodcastListRow(
                                podcast: podcast,
                                showsUnplayedBadge: showsUnplayedBadge
                            )
                            .padding(.vertical, 8)
                        }
                        if podcast.id != items.last?.id {
                            Divider().opacity(0.4)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .softTintCard()
            }
        }
    }

    /// Moves what the panel is showing onto the library's own stack.
    private func handOverPanel() {
        guard let inspected else { return }

        var moved: [Inspected] = [inspected]
        moved += panelTrail.map { .podcast($0) }

        baseDepth = path.count
        for step in moved {
            switch step {
            case .podcast(let podcast): path.append(podcast)
            case .folder(let folder): path.append(folder)
            }
        }

        handedOver = moved
        self.inspected = nil
        panelTrail = []
    }

    /// Puts it back when the player gives the column up.
    private func takeBackPanel() {
        guard !handedOver.isEmpty else { return }
        defer { handedOver = [] }

        let depth = path.count - baseDepth
        guard depth > 0, depth <= handedOver.count else { return }

        path.removeLast(depth)

        let restored = Array(handedOver.prefix(depth))
        inspected = restored.first
        pendingTrail = restored.dropFirst().compactMap {
            if case .podcast(let podcast) = $0 { podcast } else { nil }
        }
        panelTrail = []
    }

    /// Puts the panel away without moving it anywhere. Home, tapped while already
    /// on Home, means "take me back", not "hand this to the other column".
    private func dismissPanel() {
        inspected = nil
        panelTrail = []
        handedOver = []
    }

    /// Whether a tile opens the panel rather than pushing.
    private var opensInPanel: Bool { isWideWindow && allowsPanel }

    @ViewBuilder
    private func folderCell<Content: View>(_ folder: Folder, @ViewBuilder content: () -> Content) -> some View {
        // The press is worth showing only where the tile stays on screen while the show opens
        // beside it.
        if opensInPanel {
            Button { inspected = .folder(folder) } label: { content() }
                .buttonStyle(.pressable)
        } else {
            NavigationLink(value: folder) { content() }
                .buttonStyle(.plain)
        }
    }

    /// Opens a show the way a tap on its tile would, from somewhere that cannot
    /// be a `NavigationLink` — a context menu button.
    private func open(_ podcast: Podcast) {
        if opensInPanel {
            inspected = .podcast(podcast)
        } else {
            path.append(podcast)
        }
    }

    @ViewBuilder
    private func podcastCell<Content: View>(_ podcast: Podcast, @ViewBuilder content: () -> Content) -> some View {
        // Wide windows open the show beside the library instead of over it. A
        // pushed page on a 13-inch screen is a phone layout with a desert either
        // side; the panel shares the width, and Home stays where it was.
        if opensInPanel {
            Button {
                inspected = .podcast(podcast)
            } label: {
                content()
            }
            .buttonStyle(.pressable)
            .contextMenu {
                podcastMenu(podcast)
            } preview: {
                PodcastPreview(podcast: podcast)
            }
        } else {
            NavigationLink(value: podcast) {
                content()
            }
            .buttonStyle(.plain)
            .contextMenu {
                podcastMenu(podcast)
            } preview: {
                PodcastPreview(podcast: podcast)
            }
        }
    }

    private var foldersSection: some View { foldersSection(widthShare: 1) }

    private func foldersSection(widthShare: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Folders")
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Text("\(visibleFolders.count)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: gridColumns(share: widthShare), spacing: rowSpacing) {
                ForEach(visibleFolders) { folder in
                    // Wide windows send folders to the panel as well. Pushing one
                    // put it *behind* the panel, where it could not be seen or
                    // dismissed — which is what made the library feel stuck.
                    folderCell(folder) {
                        FolderTile(
                            folder: folder,
                            showsUnplayedBadge: showsUnplayedBadge,
                            columnCount: columnCount,
                            showsLabels: layout.showsLabels,
                            showsName: settings?.showFolderNamesInArtwork ?? true
                        )
                    }
                    .contextMenu {
                        Button("Rename Folder", systemImage: "pencil") {
                            folderBeingEdited = folder
                        }
                        Button("Delete Folder", systemImage: "trash", role: .destructive) {
                            library.deleteFolder(folder)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyLibrary: some View {
        if importer.isImporting {
            // The library is still empty for the first feed or two, so show the
            // import running rather than an empty-state that contradicts it.
            VStack(spacing: 14) {
                ProgressView(value: importer.progressFraction)
                    .tint(Color.appAccent)
                    .frame(maxWidth: 260)

                Text("Importing \(importer.completed) of \(importer.total)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()

                if let title = importer.currentTitle {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 40)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if sync.restoreState == .importing || sync.restoreState == .checking {
            restoringFromICloud
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyStateView(
                symbol: "square.stack.3d.up.slash",
                title: "Your library is empty",
                message: sync.restoreState == .nothingFound
                ? "There was nothing in iCloud to restore. Search Apple's directory to follow a show, or bring your subscriptions over from another app."
                : "Search Apple's directory to follow a show, or bring your subscriptions over from another app.",
                // Search first: pasting a feed URL is the rare path, and it has
                // its own button on the Discover screen for anyone who wants it.
                actionTitle: "Find Podcasts",
                action: { selectedTab.wrappedValue = .search },
                secondaryActionTitle: "Import OPML",
                secondaryAction: { isPickingOPML = true }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Shown instead of the empty state while iCloud is sending a library back.
    private var restoringFromICloud: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)

            VStack(spacing: 6) {
                Text(sync.restoreState == .checking ? "Checking iCloud" : "Restoring from iCloud")
                    .font(.headline)

                Text(sync.restoreState == .checking
                     ? "Looking for a library to bring back."
                     : "Fetching your podcasts, folders, playlists, bookmarks and listening history. Episodes are fetched from the feeds once those land.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }

            // A direct instruction, because the previous wording — "you can leave the app open" —
            // described neither staying nor leaving and left the reader to guess which was meant.
            Text("Keep Eavesdrop open until this finishes. It can take a few minutes on a large library.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .task(id: restoreTick) {
            try? await Task.sleep(for: .seconds(1))
            restoreTick += 1
        }
    }

    // MARK: - Header

    /// The screen's own big title, replacing the system navigation bar — with the "···" beside it
    /// holding everything that isn't about one podcast or folder: creating and managing folders,
    /// the two ways of adding a show, the screens reached from…
    // No gutter of its own: the LazyVStack hosting this already carries one,
    // and doubling it put the title and the ··· at 32 while every section
    // heading and grid below them sat at 16.
    private var header: some View {
        PageHeader(title: "Home") { overflowMenu }
    }

    private var overflowMenu: some View {
        Menu {
            Button("New Folder…", systemImage: "folder.badge.plus") {
                // Menu route: a brand-new folder with nothing pre-ticked.
                folderEditorSeed.removeAll()
                showingFolderEditor = true
            }
            Button("Smart Folders…", systemImage: "wand.and.sparkles") {
                showingSmartFolders = true
            }
            if !folders.isEmpty {
                Button("Dissolve Folders…", systemImage: "folder.badge.minus") {
                    showingDissolveFolders = true
                }
            }

            Divider()

            Button("Add by URL…", systemImage: "link.badge.plus") {
                showingAddByURL = true
            }
            Button("Import OPML…", systemImage: "square.and.arrow.down") {
                isPickingOPML = true
            }

            Divider()

            Button("Transfers", systemImage: "arrow.down.circle") {
                showingTransfers = true
            }
            Button("Listening Stats", systemImage: "chart.bar.xaxis") {
                showingStats = true
            }
            Button("Settings", systemImage: "gearshape") {
                showingSettings = true
            }

            Divider()

            Menu("Layout & Density", systemImage: "square.grid.2x2") {
                Picker("View", selection: layoutBinding) {
                    ForEach(LibraryLayout.allCases) { option in
                        Label(option.label, systemImage: option.symbol).tag(option)
                    }
                }
                if layout.isGrid {
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        Picker("Density", selection: $padDensityRaw) {
                            ForEach(PadDensity.allCases) { option in
                                Text(option.label).tag(option.rawValue)
                            }
                        }
                    } else {
                        Picker("Density", selection: densityBinding) {
                            ForEach(3...4, id: \.self) { count in
                                Text("\(count) per row").tag(count)
                            }
                        }
                    }
                }
            }
            Button("Section Order…", systemImage: "arrow.up.arrow.down") {
                showingReorderHome = true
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

    /// Written through the store rather than the view, so the change is saved
    /// and Home animates to it exactly as the Appearance settings screen does —
    /// this menu reaches the same two settings from a second, closer door.
    private var layoutBinding: Binding<LibraryLayout> {
        Binding(
            get: { layout },
            set: { newValue in
                guard let settings else { return }
                withAnimation(.snappy) { settings.libraryLayout = newValue }
                library.save()
            }
        )
    }

    private var densityBinding: Binding<Int> {
        Binding(
            get: { min(max(settings?.gridColumnCount ?? 3, 3), 4) },
            set: { newValue in
                guard let settings else { return }
                withAnimation(.snappy) { settings.gridColumnCount = newValue }
                library.save()
            }
        )
    }

    /// Sits beside the podcast count rather than in a menu, so the current order
    /// is visible without opening anything.
    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $librarySort) {
                ForEach(LibrarySort.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.caption.weight(.semibold))
                .frame(width: 30, height: 26)
                .glassEffect(.regular, in: .capsule)
        }
        .accessibilityLabel("Sort: \(librarySort.label)")
    }

    @ViewBuilder
    private func podcastMenu(_ podcast: Podcast) -> some View {
        Button(
            podcast.isPinned ? "Unpin" : "Pin to Top",
            systemImage: podcast.isPinned ? "pin.slash" : "pin.fill"
        ) {
            library.togglePin(podcast)
        }

        Menu("Move to Folder", systemImage: "folder") {
            ForEach(folders) { folder in
                Button {
                    library.move(podcast, to: folder)
                } label: {
                    Label(folder.name, systemImage: podcast.folder == folder ? "checkmark" : "folder")
                }
            }
            Divider()
            Button("New Folder…", systemImage: "folder.badge.plus") {
                folderEditorSeed = [podcast.feedURL]
                showingFolderEditor = true
            }
            if podcast.folder != nil {
                Button("Remove from Folder") { library.move(podcast, to: nil) }
            }
        }

        Button("Refresh", systemImage: "arrow.clockwise") {
            Task { await library.refresh(podcast) }
        }

        Divider()

        Button("Unfollow", systemImage: "trash", role: .destructive) {
            library.unsubscribe(podcast)
        }
    }

    private var seededPodcasts: [Podcast] {
        podcasts.filter { folderEditorSeed.contains($0.feedURL) }
    }


    // MARK: - Derived collections

    /// Clamped on read so a 5 stored before that option was removed still works.
    private var columnCount: Int {
        // A wide window picks its count from the density *and* the orientation.
        guard isWideWindow else { return min(max(settings?.gridColumnCount ?? 3, 3), 4) }

        // The count the density asks for is for the whole window.
        let full = padDensity.columns(landscape: isLandscape)
        let fraction = windowSize.width > 0 ? windowWidth / windowSize.width : 1
        return max(2, Int((CGFloat(full) * fraction).rounded()))
    }

    @AppStorage("padDensity") private var padDensityRaw = PadDensity.standard.rawValue
    private var padDensity: PadDensity { PadDensity(rawValue: padDensityRaw) ?? .standard }
    private var isLandscape: Bool { windowSize.width > windowSize.height }

    /// Measured off the container, not the screen: split view and Stage Manager
    /// both hand the app less than the device has. Height only — the width is
    /// worked out rather than measured, below.
    @State private var paneSize = CGSize(width: 390, height: 800)

    /// How wide this pane is, from what is open rather than from the layout.
    private var paneWidth: CGFloat {
        max(0, windowSize.width - reservedWidth - (inspected != nil ? panelWidth + 1 : 0))
    }
    private var windowWidth: CGFloat { paneWidth }

    /// The whole window, not this pane. Opening the side panel takes width away
    /// from the library; judged on what is left, it decided it was a phone and
    /// laid itself out as one — three enormous tiles in a narrow column.
    @Environment(\.windowSize) private var windowSize

    private var showsUnplayedBadge: Bool {
        settings?.showUnplayedBadge ?? true
    }

    /// Fixed columns rather than adaptive, so the density picker is exact.
    private var gridColumns: [GridItem] { gridColumns(share: 1) }

    private func gridColumns(share: CGFloat) -> [GridItem] {
        let count = share < 1
            ? max(Int((CGFloat(columnCount) * share).rounded()), 2)
            : columnCount
        return Array(
            repeating: GridItem(.flexible(), spacing: gridSpacing, alignment: .top),
            count: count
        )
    }

    private var gridSpacing: CGFloat {
        // Artwork-only packs in tight; the labelled grid needs room for two lines.
        if !layout.showsLabels { return columnCount >= 4 ? 5 : 6 }
        return columnCount >= 4 ? 11 : 16
    }

    private var rowSpacing: CGFloat {
        layout.showsLabels ? gridSpacing + 4 : gridSpacing
    }

    private func ordered(_ items: [Podcast]) -> [Podcast] {
        switch librarySort {
        case .title:
            items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .recentlyAdded:
            items.sorted { $0.dateAdded > $1.dateAdded }
        case .recentlyUpdated:
            items.sorted { ($0.latestEpisodeDate ?? .distantPast) > ($1.latestEpisodeDate ?? .distantPast) }
        case .unplayed:
            // Same count as the badge on the artwork, deliberately: a sort and a
            // badge that disagree about what "unplayed" means is worse than
            // either alone.
            items.sorted { LibraryMetrics.shared.unplayedCount(for: $0) > LibraryMetrics.shared.unplayedCount(for: $1) }
        }
    }

    private var pinned: [Podcast] {
        podcasts.filter(\.isPinned).sorted { $0.pinnedOrder < $1.pinnedOrder }
    }

    /// Podcasts shown at the top level: not pinned above, and not tucked into a folder.
    private var loose: [Podcast] {
        ordered(podcasts.filter { !$0.isPinned && $0.folder == nil })
    }

    private var visibleFolders: [Folder] { folders }
}

/// Context-menu preview for a podcast.
private struct PodcastPreview: View {
    var podcast: Podcast

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ArtworkView(url: podcast.artworkImageURL, cornerRadius: 14)
                .frame(width: 220, height: 220)
            Text(podcast.title)
                .font(.headline)
                .lineLimit(2)
            Text(podcast.displayAuthor)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !podcast.summary.isEmpty {
                Text(podcast.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
        }
        .frame(width: 240)
        .padding(16)
    }
}

/// How a view inside the iPad's side panel pushes within it.
private struct PanelOpenPodcastKey: EnvironmentKey {
    static let defaultValue: ((Podcast) -> Void)? = nil
}

extension EnvironmentValues {
    var panelOpenPodcast: ((Podcast) -> Void)? {
        get { self[PanelOpenPodcastKey.self] }
        set { self[PanelOpenPodcastKey.self] = newValue }
    }
}

/// The wide window's side panel.
private struct InspectorPanel: View {
    var inspected: LibraryView.Inspected
    /// Steps to walk back into on the way in, when this panel is being restored
    /// after the player borrowed the column.
    var initialTrail: [Podcast] = []
    /// Shuts the panel, for a view at its root that has asked to leave.
    var onClose: () -> Void
    /// Told about shows opened inside the panel, so the library can carry the
    /// trail over if the player takes this column.
    var onOpenPodcast: (Podcast) -> Void

    @State private var path = NavigationPath()
    @State private var didSeed = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                // Handed only to the root.
                switch inspected {
                case .podcast(let podcast): PodcastDetailView(podcast: podcast, onClosePanel: onClose)
                case .folder(let folder): FolderDetailView(folder: folder, onClosePanel: onClose)
                }
            }
            // The panel is its own navigation stack, so the swipe-back has to be
            // claimed here too — without it a show pushed inside a panel can only be
            // left by its chevron.
            .interactivePopEnabled()
            .navigationDestination(for: Podcast.self) { PodcastDetailView(podcast: $0) }
            .navigationDestination(for: Folder.self) { FolderDetailView(folder: $0) }
            .navigationDestination(for: Episode.self) { EpisodeDetailView(episode: $0) }
        }
        .environment(\.panelOpenPodcast) { podcast in
            path.append(podcast)
            onOpenPodcast(podcast)
        }
        // Reported as it is walked, not just pushed, so the trail is rebuilt as
        // if it had been opened by hand — and can be handed over again.
        .onAppear {
            guard !didSeed else { return }
            didSeed = true
            for podcast in initialTrail {
                path.append(podcast)
                onOpenPodcast(podcast)
            }
        }
    }
}
