import SwiftData
import SwiftUI
import UIKit

/// Lets a screen send you to another tab — the empty library pointing at Search,
/// for instance. RootView owns the selection, so it publishes a binding rather
/// than every screen inventing its own way to ask.
private struct SelectedTabKey: EnvironmentKey {
    static let defaultValue: Binding<AppTab> = .constant(.library)
}

extension EnvironmentValues {
    var selectedTab: Binding<AppTab> {
        get { self[SelectedTabKey.self] }
        set { self[SelectedTabKey.self] = newValue }
    }
}

enum AppTab: Hashable {
    case library
    case playlists
    case upNext
    case latest
    case search
}

struct RootView: View {
    var storeMode: StoreMode = .local

    /// The window is wide enough for the custom bottom chrome.
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isWideChrome: Bool { sizeClass == .regular }

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemColorScheme
    @Query private var settingsRecords: [AppSettings]

    @State private var library = LibraryStore()
    @State private var selection: AppTab = .library
    @State private var showingNowPlaying = false
    /// The library's navigation stack. Held here so the player can push onto it.
    @State private var libraryPath = NavigationPath()
    @State private var windowSize = CGSize(width: 390, height: 800)
    /// Bumped to ask the library to put its side panel away.
    @State private var closeLibraryPanel = 0
    @State private var closeLatestPanel = 0
    @State private var closePlaylistsPanel = 0
    @State private var closeDiscoverPanel = 0
    @State private var closeUpNextPanel = 0
    /// Whether the dock has folded its tab strip away under a downward scroll.
    @State private var dockFold = DockFold()
    /// The standing request to send one tab's screen back to the top — see
    /// `ScrollToTopSignal`.
    @State private var scrollToTop = ScrollToTopSignal()
    /// Where the scroll was when the dock last looked.
    @State private var dockScroll = DockScrollMemory()
    /// Whether a keyboard is on screen. The dock steps aside for it, the way
    /// the system's own bar does.
    @State private var keyboardIsUp = false
    /// The dock's height as it stands unfolded, published to every tab so a
    /// screen pushed on top of one can top up its bottom inset to match — see
    /// `dockHeight` and the note on `ReportsScrollToDock`.
    @State private var dockReservation = DockReservation()
    @State private var didBootstrap = false
    /// The scene turns active immediately after launch, so its sweep would run
    /// alongside the launch sequence and fight it for the main actor.
    @State private var didFinishLaunchWork = false
    /// Where the mini player's play button was when it was held, so the
    /// confirmation can be pointed at it. See the overlay in `tabs(settings:)`.
    @State private var stopAnchor: CGRect = .zero
    @State private var showingStopConfirm = false
    /// Bumped when Search is tapped while already on Search.
    @State private var searchFocusTicks = 0
    /// Ties the full player to the mini player so it grows out of, and shrinks
    /// back into, the accessory bar rather than sliding up as a separate card.
    @Namespace private var playerTransition

    private var settings: AppSettings? { settingsRecords.first }

    var body: some View {
        Group {
            if let settings {
                tabs(settings: settings)
            } else {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .overlay {
            if LaunchGate.shared.isCovering { LaunchCover() }
        }
        .task {
            bootstrap()
            // Backstop: whatever happens to the warm, the logo goes away.
            try? await Task.sleep(for: LaunchGate.timeout)
            LaunchGate.shared.lower()
        }
        .onChange(of: scenePhase) { _, phase in
            // Both sweeps walk every episode, which would fight a running import for the main
            // thread.
            if phase == .active, didFinishLaunchWork, !OPMLImportCoordinator.shared.isImporting {
                // Coming back to the foreground is when CloudKit changes have
                // usually landed, so that's the moment to collapse duplicates.
                Task { @MainActor in
#if DEBUG || PERF_LOGGING
                    Diagnostics.log("foreground sweep (refresh on open: \(settings?.refreshOnLaunch ?? false), records: \(settingsRecords.count))")
                Diagnostics.log(Diagnostics.footprint())
                    await Diagnostics.measure("deduplicate") { await SyncCoordinator.shared.deduplicate() }
                    Diagnostics.measure("maintenance") { AutomationEngine.shared.runMaintenance() }
                    if settings?.refreshOnLaunch ?? false {
                        await Diagnostics.measure("refreshAll(foreground)") { await library.refreshAll() }
                    }
#else
                    await SyncCoordinator.shared.deduplicate()
                    AutomationEngine.shared.runMaintenance()
                    if settings?.refreshOnLaunch ?? false {
                        await library.refreshAll()
                    }
#endif
                }
            }

            // Leaving the screen is when the in-app download line stops having
            // anybody to run it. Everything still waiting goes to the session,
            // which carries on with the app closed.
            if phase == .background {
                DownloadManager.shared.releaseWaiting()
            }

            // Ungated, and separate from the sweeps above: arming a wake touches neither the
            // library nor the network, so it must not wait on launch work or stand aside for an
            // import.
            if phase == .active {
                Task { await BackgroundRefresh.rearmIfDropped(context: "foreground") }
            }

            if phase == .background {
                // Written before any of the work below, and paired with a line after it, because
                // the gap between them is a question the log could not previously answer.
                let leaving = CFAbsoluteTimeGetCurrent()
                Diagnostics.log("leaving: background")
                // Was an unconditional `schedule()` — see the comment on
                // `rearmIfDropped` for why that starved the very thing it exists
                // to keep alive on a phone opened more often than every 30 minutes.
                Task { await BackgroundRefresh.rearmIfDropped(context: "background") }
                // The position is written on a long interval while playing, so
                // leaving is the moment to bank it rather than carry up to half a
                // minute of listening into a state with no scene to save from.
                PlayerEngine.shared.bankPosition()
                // Nothing on screen to draw a cover on from here, and what is
                // held is counted against the app when iOS chooses who to end.
                ArtworkCache.shared.releaseMemory()
                Diagnostics.log(String(
                    format: "leaving: done in %.0fms, artwork memory released; ",
                    (CFAbsoluteTimeGetCurrent() - leaving) * 1000
                ) + Diagnostics.footprint())
            }
        }
        // An episode finishing with nothing queued clears the player, and a
        // full-screen player with nothing in it is a blank screen the reader has
        // to swipe out of. Close it for them.
        .onChange(of: PlayerEngine.shared.hasEpisode) {
            guard !PlayerEngine.shared.hasEpisode else { return }
            showingNowPlaying = false
        }
        // Opening the player on play is opt-in, and only for a deliberate start: the queue moving
        // to the next episode by itself must never take over the screen of somebody who is
        // listening while doing something else.
        .onChange(of: PlayerEngine.shared.deliberateStarts) {
            guard settings?.openPlayerOnPlay ?? false else { return }
            showingNowPlaying = true
        }
        // A restore leaves the library with shows and no episodes.
        .onChange(of: SyncCoordinator.shared.isImporting) {
            guard !SyncCoordinator.shared.isImporting,
                  didFinishLaunchWork,
                  !library.hasCompletedSweep,
                  !OPMLImportCoordinator.shared.isImporting,
                  libraryLooksRestored else { return }

            // Forced, because feed freshness is the wrong question here.
            Task { @MainActor in
#if DEBUG || PERF_LOGGING
                Diagnostics.log("import finished; fetching episodes")
                await Diagnostics.measure("refreshAll(post-restore)") { await library.refreshAll(force: true, announce: true) }
#else
                await library.refreshAll(force: true, announce: true)
#endif
            }
        }
    }

    /// Whether the library has shows but not their episodes.
    private var libraryLooksRestored: Bool {
        let podcasts = (try? context.fetchCount(FetchDescriptor<Podcast>())) ?? 0
        let episodes = (try? context.fetchCount(FetchDescriptor<Episode>())) ?? 0
        guard podcasts > 0 else { return false }
#if DEBUG || PERF_LOGGING
        Diagnostics.log("restore check: podcasts=\(podcasts) episodes=\(episodes)")
#endif
        return episodes < podcasts
    }

    @ViewBuilder
    private func tabs(settings: AppSettings) -> some View {
        Group {
            if isWideChrome {
                wideRoot(settings: settings)
            } else {
                phoneTabs(settings: settings)
            }
        }
        // Published to both chromes at once. Which screen answers is the
        // screen's own business — the signal names a tab and every scroll view
        // wearing `scrollsToTop(on:)` ignores the ones that are not it.
        .environment(\.scrollToTop, scrollToTop)
        // Measured from the space this view is *given*, never from what it draws.
        .overlay(alignment: .topLeading) {
            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin
                Color.clear
                    .frame(width: stopAnchor.width, height: stopAnchor.height)
                    // It sits directly on top of the play button. Without this it
                    // would take the taps meant for it, and the control it points
                    // at would stop working.
                    .allowsHitTesting(false)
                    // Attached here, inside the placement, and both halves of that matter.
                    .stopAndClearConfirmation(
                        isPresented: $showingStopConfirm,
                        queued: PlayerEngine.shared.upNext.count
                    ) {
                        PlayerEngine.shared.stopAndClearQueue()
                    }
                    .position(
                        x: stopAnchor.midX - origin.x,
                        y: stopAnchor.midY - origin.y
                    )
            }
            .ignoresSafeArea()
        }
        // Watched at the root rather than inside one of the two, because both
        // the phone's dock and the wide window's bar have to get out of the
        // keyboard's way and only the phone was doing it.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardIsUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardIsUp = false
        }
        .modifier(WindowSizeReader(size: $windowSize))
        .environment(\.windowSize, windowSize)
        .environment(library)
        .environment(PlayerEngine.shared)
        .environment(DownloadManager.shared)
        .environment(AutomationEngine.shared)
        .environment(SyncCoordinator.shared)
        .environment(OPMLImportCoordinator.shared)
        .environment(\.appSettings, settings)
        .environment(\.selectedTab, tabSelection)
        // No `.tint` of its own any more: the accent is the asset catalogue's
        // AccentColor, which is what SwiftUI reaches for unasked.
        .preferredColorScheme(colorScheme(for: settings.appearance))
        .sheet(item: $library.pendingSetupPodcast) { podcast in
            PodcastSetupSheet(podcast: podcast)
                .environment(library)
                .environment(\.appSettings, settings)
        }
        // Presented from the root so it covers whichever screen started the import.
        .fullScreenCover(isPresented: Binding(
            get: { OPMLImportCoordinator.shared.isShowingProgress },
            set: { _ in }
        )) {
            ImportProgressCover()
                .environment(OPMLImportCoordinator.shared)
                .environment(\.appSettings, settings)
        }
        // The phone's full-screen player. The iPad draws its own column in
        // `wideRoot` instead, so this must never fire there.
        .fullScreenCover(isPresented: Binding(
            get: { !isWideChrome && showingNowPlaying },
            set: { if !$0 { showingNowPlaying = false } }
        )) {
            NowPlayingView(onOpenPodcast: { podcast in
                // Put the player away and land on the real page, rather than
                // stacking a copy of it over the top of the player.
                showingNowPlaying = false
                selection = .library
                libraryPath.append(podcast)
            })
                .navigationTransition(.zoom(sourceID: Self.playerTransitionID, in: playerTransition))
                // The cover paints an opaque backing of its own beneath the player's backdrop.
                .presentationBackground(.clear)
                .environment(library)
                .environment(PlayerEngine.shared)
                .environment(DownloadManager.shared)
                .environment(\.appSettings, settings)
        }
    }

    /// Tapping Search while already on Search puts the cursor in the field, so the keyboard comes
    /// up without reaching for the top of the screen.
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { selection },
            set: { tapped in
                if tapped == .search, selection == .search {
                    searchFocusTicks += 1
                }
                selection = tapped
            }
        )
    }

    private static let playerTransitionID = "now-playing"

    /// Nil hands the decision back to the system.
    private func colorScheme(for theme: AppTheme) -> ColorScheme? {
        switch theme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// The scheme actually in force, with `.system` resolved against the device.
    private func resolvedScheme(_ theme: AppTheme) -> ColorScheme {
        if let explicit = colorScheme(for: theme) { return explicit }
        _ = systemColorScheme
        return SystemAppearance.current
    }

    private func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true

        // Armed here as well as on backgrounding: a first launch that is never backgrounded before
        // being killed would otherwise leave nothing queued, and with the launch sweep off that is
        // the only thing keeping the library current on its own.
        BackgroundRefresh.schedule()

        LibraryMetrics.shared.configure(context: context)
        SyncCoordinator.shared.configure(context: context, mode: storeMode)

        // Cheap when there is nothing to do — a local flag, not a round trip — and the only thing
        // that repairs a subscription lost to a restore, a signed-out account signing back in, or a
        // save that failed the first time and was never retried.
        Task { await NewEpisodePush.reconcile(context: context) }

        let settings = AppSettings.current(in: context)
        library.configure(context: context, settings: settings)
        DownloadManager.shared.configure(context: context)
        AutomationEngine.shared.configure(context: context, settings: settings)
        PlayerEngine.shared.configure(context: context, settings: settings)

        // Everything that walks the library happens after the first frame.
        Task(priority: .userInitiated) { @MainActor in
            await library.prefetchVisibleArtwork()
#if DEBUG || PERF_LOGGING
            let podcasts = (try? context.fetchCount(FetchDescriptor<Podcast>())) ?? -1
            let episodes = (try? context.fetchCount(FetchDescriptor<Episode>())) ?? -1
            Diagnostics.log("library podcasts=\(podcasts) episodes=\(episodes)")
            await Diagnostics.measure("deduplicate") { await SyncCoordinator.shared.deduplicate() }
            Diagnostics.measure("maintenance") { AutomationEngine.shared.runMaintenance() }
            if settings.refreshOnLaunch {
                await Diagnostics.measure("refreshAll(launch)") { await library.refreshAll() }
            }
            Task(priority: .utility) { await library.prefetchRemainingArtwork() }
            Task(priority: .utility) {
                let urls = PlayerEngine.shared.upNext.compactMap(\.displayArtworkURL)
                await library.prefetchQueueArtwork(urls)
            }
            EntityRepair.runIfNeeded(container: context.container)
            EpisodeStateSync.reconcileInBackground(container: context.container)
            // Nothing ever removed artwork from disk, and every image displayed
            // was written there. Bounded once per launch, at the lowest priority.
            Task(priority: .background) { await ArtworkCache.trimDisk() }
            didFinishLaunchWork = true
#else
            await SyncCoordinator.shared.deduplicate()
            AutomationEngine.shared.runMaintenance()

            if settings.refreshOnLaunch {
                await library.refreshAll()
            }
            Task(priority: .utility) { await library.prefetchRemainingArtwork() }
            Task(priority: .utility) {
                let urls = PlayerEngine.shared.upNext.compactMap(\.displayArtworkURL)
                await library.prefetchQueueArtwork(urls)
            }
            EntityRepair.runIfNeeded(container: context.container)
            EpisodeStateSync.reconcileInBackground(container: context.container)
            // Nothing ever removed artwork from disk, and every image displayed
            // was written there. Bounded once per launch, at the lowest priority.
            Task(priority: .background) { await ArtworkCache.trimDisk() }
            didFinishLaunchWork = true
#endif
        }
    }

    /// The wide window's root: no `TabView` at all.
    private func wideRoot(settings: AppSettings) -> some View {
        HStack(spacing: 0) {
            Group {
                switch tabSelection.wrappedValue {
                case .library:
                LibraryView(
                    path: $libraryPath,
                    // With the player holding the right panel, the library is the
                    // phone: folders and shows push, with back buttons, and no
                    // second panel ever opens beside the first.
                    closePanelRequests: closeLibraryPanel,
                    // Two panels and a library do not fit. While the player has
                    // the column the library pushes like a phone; the show it was
                    // showing moves with it, and comes back when the player goes.
                    playerTakesPanel: showingNowPlaying,
                    // So the library can work out its own width instead of
                    // measuring it while it moves.
                    reservedWidth: showingNowPlaying ? playerPanelWidth + 1 : 0
                )
                case .playlists:
                    PlaylistsView(
                        closePanelRequests: closePlaylistsPanel,
                        playerTakesPanel: showingNowPlaying,
                        reservedWidth: showingNowPlaying ? playerPanelWidth + 1 : 0
                    )
                // The same bargain the library makes, for the same reason: the
                // list is what the screen is for, and a push replaces it to show
                // one episode.
                case .latest:
                    LatestView(
                        closePanelRequests: closeLatestPanel,
                        playerTakesPanel: showingNowPlaying,
                        reservedWidth: showingNowPlaying ? playerPanelWidth + 1 : 0
                    )
                case .upNext: UpNextView(closePanelRequests: closeUpNextPanel)
                case .search:
                    DiscoverView(
                        focusRequest: searchFocusTicks,
                        closePanelRequests: closeDiscoverPanel,
                        playerTakesPanel: showingNowPlaying,
                        reservedWidth: showingNowPlaying ? playerPanelWidth + 1 : 0
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Same bargain as the library's own panel: this width steps the instant the player
            // opens, and is explicitly not animated — which leaves the player free to slide into
            // the space it gives up without resizing everything in here frame by frame…
            .frame(width: showingNowPlaying ? max(0, windowSize.width - playerPanelWidth - 1) : nil)
            .animation(nil, value: showingNowPlaying)

            // The player as a column, not a sheet.
            if showingNowPlaying {
                Rectangle()
                    .fill(.separator)
                    .frame(width: 1)
                    .ignoresSafeArea()

                NowPlayingView(
                    onOpenPodcast: { podcast in
                        showingNowPlaying = false
                        selection = .library
                        libraryPath.append(podcast)
                    },
                    onClose: { showingNowPlaying = false },
                    isPanel: windowSize.height > windowSize.width
                )
                .frame(width: playerPanelWidth)
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.28), value: showingNowPlaying)

        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            wideBottomBar(settings: settings)
        }
    }

    /// Wide enough for the stacked layout to breathe, narrow enough to leave the
    /// library usable beside it. A little more in landscape, where there is more
    /// to give and a third panel to fit.
    private var playerPanelWidth: CGFloat {
        windowSize.width > windowSize.height ? 400 : 360
    }


    @ViewBuilder
    private func phoneTabs(settings: AppSettings) -> some View {
        @Bindable var library = library

        // Words, not symbols — the dock the mockups draw is a five-segment strip of plain text with
        // the chosen one on a lit pill.
        TabView(selection: tabSelection) {
            Tab(value: AppTab.library) {
                LibraryView(path: $libraryPath)
                    .modifier(HostedTab(onScroll: noteDockScroll))
            }

            Tab(value: AppTab.playlists) {
                PlaylistsView(closePanelRequests: closePlaylistsPanel)
                    .modifier(HostedTab(onScroll: noteDockScroll))
            }

            Tab(value: AppTab.latest) {
                LatestView(closePanelRequests: closeLatestPanel)
                    .modifier(HostedTab(onScroll: noteDockScroll))
            }

            Tab(value: AppTab.upNext) {
                UpNextView(closePanelRequests: closeUpNextPanel)
                    .modifier(HostedTab(onScroll: noteDockScroll))
            }

            // No search role.
            Tab(value: AppTab.search) {
                DiscoverView(
                    focusRequest: searchFocusTicks,
                    closePanelRequests: closeDiscoverPanel
                )
                .modifier(HostedTab(onScroll: noteDockScroll))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Nothing at all while a keyboard is up.
            if !keyboardIsUp {
                phoneDock(settings: settings)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        dockReservation.note($0, hasEpisode: PlayerEngine.shared.hasEpisode)
                    }
            }
        }
        // Read by `ReportsScrollToDock` on every screen this `TabView` hosts,
        // pushed ones included — an `@Environment` value reaches a page pushed
        // on a tab's own stack the way this inset itself does not.
        .environment(\.dockHeight, keyboardIsUp ? 0 : dockReservation.height(hasEpisode: PlayerEngine.shared.hasEpisode))
#if DEBUG || PERF_LOGGING
        // Marks the switch so the frame log can be read against it: a hitch a
        // tenth of a second after this line is the tab arriving, not scrolling.
        .onChange(of: tabSelection.wrappedValue) {
            Diagnostics.log("tab -> \(String(describing: tabSelection.wrappedValue))")
            // And again once the main actor is free, so the gap between the two
            // is how long the tab took to become usable rather than how long the
            // switch took to register.
            let asked = CFAbsoluteTimeGetCurrent()
            Task { @MainActor in
                Diagnostics.log(String(
                    format: "tab settled after %.0fms",
                    (CFAbsoluteTimeGetCurrent() - asked) * 1000
                ))
            }
        }
#endif
    }

    // MARK: - The dock

    /// One glass capsule: the mini player over a five-segment text strip, at the artboards'
    /// `left:14 right:14 bottom:20`, radius 32, `padding:8`.
    @ViewBuilder
    private func phoneDock(settings: AppSettings) -> some View {
        let isDark = resolvedScheme(settings.appearance) == .dark

        let hasEpisode = PlayerEngine.shared.hasEpisode

        // Folded only ever happens with something playing — see `noteDockScroll`.
        DockContent(fold: dockFold, hasEpisode: hasEpisode) {
            HStack(spacing: 8) {
                collapsedPagePill(isDark: isDark)
                miniPlayer(
                    isDark: isDark,
                    insets: EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 6)
                )
            }
        } expanded: {
            if hasEpisode {
                // The artboards' own row padding. The 10 at the bottom is
                // what separates the row from the strip — the two dock
                // children have no gap of their own.
                miniPlayer(
                    isDark: isDark,
                    insets: EdgeInsets(top: 4, leading: 4, bottom: 10, trailing: 6)
                )
            }

            tabStrip(isDark: isDark)
        }
        .padding(8)
        .glassEffect(.regular, in: .rect(cornerRadius: 32, style: .continuous))
        // On the capsule, not on the mini player inside it — the row is what becomes the player,
        // but the capsule is what the transition actually takes hold of.
        .matchedTransitionSource(id: Self.playerTransitionID, in: playerTransition) { source in
            source
                .clipShape(.rect(cornerRadius: 32, style: .continuous))
                .background(.clear)
        }
        .padding(.horizontal, 14)
        // The artboards put the capsule 20 from the bottom of a frame with no
        // home indicator in it. The inset already clears the indicator, so this
        // is what is left to add rather than the whole 20.
        .padding(.bottom, 10)
        .animation(.snappy(duration: 0.26), value: PlayerEngine.shared.hasEpisode)
    }

    /// The mini player, wherever in the dock it is standing.
    private func miniPlayer(isDark: Bool, insets: EdgeInsets) -> some View {
        MiniPlayerView(
            onExpand: { showingNowPlaying = true },
            onRequestStop: { anchor in
                stopAnchor = anchor
                showingStopConfirm = true
            },
            rowInsets: insets
        )
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    /// The folded strip: the segment you are on, still lit, and still a button
    /// — it puts the other four back rather than waiting for a scroll.
    private func collapsedPagePill(isDark: Bool) -> some View {
        Button {
            unfoldDock()
        } label: {
            Text(Self.label(for: selection))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Self.dockLabel(isDark))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background {
                    Capsule()
                        .fill(.white.opacity(isDark ? 0.16 : 1))
                        .shadow(color: .black.opacity(isDark ? 0 : 0.08), radius: 1.5, y: 1)
                        .frame(height: 38)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label(for: selection))
        .accessibilityHint("Shows the other tabs")
    }

    /// The ink for a word in the dock, taken from the same answer its pill is filled from.
    static func dockLabel(_ isDark: Bool) -> Color {
        isDark ? .white : Metrics.softTintInk
    }

    /// One list of names, so the strip and the folded pill cannot disagree.
    static func label(for tab: AppTab) -> String {
        switch tab {
        case .library: "Home"
        case .playlists: "Playlists"
        case .latest: "Latest"
        case .upNext: "Up Next"
        case .search: "Search"
        }
    }

    /// The five destinations, left to right, as both bars draw them.
    static let stripOrder: [AppTab] = [.library, .playlists, .latest, .upNext, .search]

    /// Cmd-1…5, in the order they are drawn.
    private static func shortcut(at index: Int) -> KeyEquivalent {
        KeyEquivalent(Character("\(index + 1)"))
    }

    /// Ink at 6% behind five equal segments, the chosen one on a white pill.
    private func tabStrip(isDark: Bool) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(Self.stripOrder.enumerated()), id: \.element) { index, tab in
                stripTab(tab, shortcut: Self.shortcut(at: index), isDark: isDark)
            }
        }
        .padding(4)
        .background {
            Capsule().fill(Metrics.softTintInk.opacity(isDark ? 0.35 : 0.06))
        }
        .modifier(TabStripDrag { selection = $0 })
    }

    private func stripTab(_ tab: AppTab, shortcut: KeyEquivalent, isDark: Bool) -> some View {
        let label = Self.label(for: tab)
        let isSelected = selection == tab
        return Button {
            // Tapping the tab you are already on goes back to its root and to the top of it — the
            // behaviour the system bar gave us, put back by hand.
            if isSelected {
                scrollToTop = ScrollToTopSignal(tab: tab, count: scrollToTop.count + 1)
                switch tab {
                case .library:
                    libraryPath = NavigationPath()
                    closeLibraryPanel += 1
                case .playlists: closePlaylistsPanel += 1
                case .latest: closeLatestPanel += 1
                case .upNext: closeUpNextPanel += 1
                case .search: closeDiscoverPanel += 1
                }
            }
            tabSelection.wrappedValue = tab
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isSelected ? Self.dockLabel(isDark) : Self.dockLabel(isDark).opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // Drawn at the artboards' 38, tapped at the 44 the audit asks for.
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(.white.opacity(isDark ? 0.16 : 1))
                            .shadow(color: .black.opacity(isDark ? 0 : 0.08), radius: 1.5, y: 1)
                            .frame(height: 38)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Both put back by hand: the trait VoiceOver reads a tab bar by, and the
        // Cmd-1…5 the system bar answered.
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .keyboardShortcut(shortcut, modifiers: .command)
        .animation(.snappy(duration: 0.22), value: isSelected)
    }

    /// Folds the strip away under a downward scroll and brings it back on the
    /// way up — what `.tabBarMinimizeBehavior(.onScrollDown)` did, and what the
    /// "Pin the player bar" switch turns off.
    private func noteDockScroll(_ y: CGFloat) {
        // Folding is for making room for the mini player.
        let canFold = PlayerEngine.shared.hasEpisode && !(settings?.pinPlayerBar ?? false)
        guard canFold else {
            unfoldDock()
            dockScroll.lastY = y
            return
        }

        let delta = y - dockScroll.lastY
        // A threshold, so a rubber-band settle or a one-pixel jitter does not
        // flip it; and never folded at the very top, where the content has not
        // yet asked for the room.
        guard abs(delta) > 6 else { return }
        dockScroll.lastY = y

        let shouldFold = delta > 0 && y > 40
        guard shouldFold != dockFold.collapsed else { return }
        // Animated here rather than by a modifier watching the value: the
        // modifier re-evaluated on every pass over this view, and this fires
        // only on the two frames where the answer actually changes.
        withAnimation(.snappy(duration: 0.26)) { dockFold.collapsed = shouldFold }
    }

    private func unfoldDock() {
        guard dockFold.collapsed else { return }
        withAnimation(.snappy(duration: 0.26)) { dockFold.collapsed = false }
    }

    /// The wide window's bottom chrome: tabs on the left, player on the right.
    private func wideBottomBar(settings: AppSettings) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            HStack(spacing: 3) {
                ForEach(Self.stripOrder, id: \.self) { tab in
                    wideTab(tab, Self.label(for: tab))
                }
            }
            .padding(4)
            .background {
                Capsule().fill(.primary.opacity(0.06))
            }
            .modifier(TabStripDrag { selection = $0 })
            .padding(6)
            .glassEffect(.regular, in: .capsule)

            Spacer(minLength: 12)

            // Not while the player has a panel of its own: the mini player would
            // be a smaller copy of the thing directly above it.
            if PlayerEngine.shared.hasEpisode, !showingNowPlaying {
                MiniPlayerView(
                    onExpand: { showingNowPlaying = true },
                    onRequestStop: { anchor in
                        stopAnchor = anchor
                        showingStopConfirm = true
                    }
                )
                .environment(\.colorScheme, resolvedScheme(settings.appearance))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: 480)
                .glassEffect(.regular, in: .capsule)
                .matchedTransitionSource(id: Self.playerTransitionID, in: playerTransition) { source in
                    source.clipShape(.rect(cornerRadius: 26))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    /// Plain text pills, selection shown by a lit background rather than an accent-coloured label —
    /// the accent is reserved for links and active state elsewhere, and the dock's own selected
    /// pill in the mockups is just full-strength ink on white…
    private func wideTab(_ tab: AppTab, _ label: String) -> some View {
        let isSelected = tabSelection.wrappedValue == tab
        return Button {
            // Home, tapped while already on Home, is the way back: it pops out of whatever folder
            // or show is open and puts the library's panel away.
            if isSelected, tab == .library {
                libraryPath = NavigationPath()
                closeLibraryPanel += 1
            }
            if isSelected, tab == .latest { closeLatestPanel += 1 }
            if isSelected, tab == .playlists { closePlaylistsPanel += 1 }
            if isSelected, tab == .search { closeDiscoverPanel += 1 }
            tabSelection.wrappedValue = tab
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isSelected ? .primary : .secondary)
                // A fixed width rather than `maxWidth: .infinity`: this HStack
                // sizes to its content inside the safe-area inset below, so
                // nothing proposes it a width to divide flexible children into.
                .frame(width: 84, height: 38)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(.white.opacity(systemColorScheme == .dark ? 0.18 : 0.95))
                            .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Reports the size the app has been given.
private struct WindowSizeReader: ViewModifier {
    @Binding var size: CGSize

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }
}

/// Where the dock last saw the scroll — see `dockScroll`.
@MainActor
private final class DockScrollMemory {
    var lastY: CGFloat = 0
}

/// Whether the dock is folded — see `dockFold`.
@MainActor
@Observable
final class DockFold {
    var collapsed = false
}

/// The dock's two arrangements, and the only view that reads which one is showing.
private struct DockContent<Collapsed: View, Expanded: View>: View {
    var fold: DockFold
    var hasEpisode: Bool
    @ViewBuilder var collapsed: () -> Collapsed
    @ViewBuilder var expanded: () -> Expanded

    var body: some View {
        VStack(spacing: 0) {
            if fold.collapsed, hasEpisode {
                collapsed()
            } else {
                expanded()
            }
        }
    }
}

/// What each tab's screen is wrapped in: the system bar hidden, the app's accent put back (the root
/// tints the whole `TabView` in ink for the strip), and the screen's own scrolling reported up so
/// the dock can fold its strip away.
private struct TabStripDrag: ViewModifier {
    var onSelect: (AppTab) -> Void

    /// The strip's width, so a touch can be turned into a segment. Changes on
    /// rotation and at no other time.
    @State private var width: CGFloat = 0
    /// Which segment the finger is over. Nil between gestures, which is also
    /// how the first report of a drag is told from the ones after it.
    @State private var over: AppTab?
    /// Bumped only when a slide actually crosses into a new segment, so the
    /// tick is the crossing rather than every touch-moved event — and so
    /// tapping a tab stays silent, as it always has.
    @State private var crossings = 0

    private static let space = "tab-strip"
    /// The strip's own padding and the gap between segments, from `tabStrip`
    /// and `wideBottomBar` — both draw five equal segments the same way.
    private static let inset: CGFloat = 4
    private static let gap: CGFloat = 3

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .coordinateSpace(.named(Self.space))
            .simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        guard let tab = tab(at: value.location.x), tab != over else { return }
                        // The first report is wherever the finger went down, not
                        // a crossing: selecting it is a no-op when it is already
                        // the open page, and it should not tick.
                        let isFirst = over == nil
                        over = tab
                        onSelect(tab)
                        if !isFirst { crossings += 1 }
                    }
                    .onEnded { _ in over = nil }
            )
            .haptic(.selection, trigger: crossings)
    }

    /// Which segment a point falls in, or nil past either end — so sliding off
    /// the strip stops moving rather than pinning to the tab at that edge.
    private func tab(at x: CGFloat) -> AppTab? {
        let tabs = RootView.stripOrder
        guard width > 0, !tabs.isEmpty else { return nil }
        let inner = width - Self.inset * 2
        let segment = (inner - Self.gap * CGFloat(tabs.count - 1)) / CGFloat(tabs.count)
        guard segment > 0 else { return nil }
        let offset = x - Self.inset
        guard offset >= 0, offset <= inner else { return nil }
        let index = Int(offset / (segment + Self.gap))
        return tabs.indices.contains(index) ? tabs[index] : tabs.last
    }
}

private struct HostedTab: ViewModifier {
    var onScroll: (CGFloat) -> Void

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .tabBar)
            .tint(Color.appAccent)
            .environment(\.reportScrollToDock, onScroll)
    }
}

/// A request to put one tab's screen back at the top.
struct ScrollToTopSignal: Equatable {
    var tab: AppTab?
    var count = 0
}

private struct ScrollToTopKey: EnvironmentKey {
    static let defaultValue = ScrollToTopSignal()
}

extension EnvironmentValues {
    /// Where the dock asks the tab you are already on to go back to the top.
    var scrollToTop: ScrollToTopSignal {
        get { self[ScrollToTopKey.self] }
        set { self[ScrollToTopKey.self] = newValue }
    }
}

extension View {
    /// Applied to a tab root's own scroll view, naming the tab it belongs to.
    func scrollsToTop(on tab: AppTab) -> some View {
        modifier(ScrollsToTop(tab: tab))
    }
}

private struct ScrollsToTop: ViewModifier {
    @Environment(\.scrollToTop) private var signal
    var tab: AppTab
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: signal) { _, new in
                guard new.tab == tab else { return }
                withAnimation(.snappy(duration: 0.32)) {
                    position.scrollTo(edge: .top)
                }
            }
    }
}

private struct ReportScrollToDockKey: EnvironmentKey {
    static let defaultValue: (CGFloat) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Where a screen tells the dock how far it has been scrolled.
    var reportScrollToDock: (CGFloat) -> Void {
        get { self[ReportScrollToDockKey.self] }
        set { self[ReportScrollToDockKey.self] = newValue }
    }
}

/// How much room a screen pushed in front of the dock should leave for it.
struct DockReservation: Equatable {
    private var tallest: [Bool: CGFloat] = [:]

    /// Records a measurement of the dock, whatever state it was in at the time.
    mutating func note(_ measured: CGFloat, hasEpisode: Bool) {
        guard measured > (tallest[hasEpisode] ?? 0) else { return }
        tallest[hasEpisode] = measured
    }

    /// What to reserve, zero until the dock has been measured at all.
    func height(hasEpisode: Bool) -> CGFloat {
        tallest[hasEpisode] ?? 0
    }
}

private struct DockHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The dock's own measured height, published by the root.
    var dockHeight: CGFloat {
        get { self[DockHeightKey.self] }
        set { self[DockHeightKey.self] = newValue }
    }
}

extension View {
    /// Applied to a screen's own scroll view, and it has to be: the modifier
    /// underneath observes the scroll view it is attached to, so wrapping the
    /// screen from outside reports nothing at all.
    func reportsScrollToDock() -> some View {
        modifier(ReportsScrollToDock())
    }
}

private struct ReportsScrollToDock: ViewModifier {
    @Environment(\.reportScrollToDock) private var report
    @Environment(\.dockHeight) private var dockHeight
    /// What the system gave this screen's own scroll view before this modifier ever added anything
    /// of its own — the home indicator's inset, on a screen pushed onto a tab's stack; the dock's
    /// full height, at a tab's own root.
    @State private var systemInsetBottom: CGFloat = 0
    /// Whether `systemInsetBottom` is a confirmed reading yet.
    @State private var baselineConfirmed = false
    /// The last reading seen while still waiting for it to repeat.
    @State private var pendingInsetBottom: CGFloat?
    /// How much of this screen's own bottom inset is ours — added below, not
    /// given to us.
    @State private var appliedTopUp: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: appliedTopUp)
            }
            .onScrollGeometryChange(for: DockScrollSnapshot.self) { geometry in
                // The offset is clamped to where the content can actually rest, so a fast fling's
                // rubber-band overshoot at either end is never read as the reversal it looks like.
                let top = -geometry.contentInsets.top
                let bottom = max(top, geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height)
                let clamped = min(max(geometry.contentOffset.y, top), bottom)
                return DockScrollSnapshot(reportedY: clamped + geometry.contentInsets.top, insetBottom: geometry.contentInsets.bottom)
            } action: { _, snapshot in
                report(snapshot.reportedY)
                guard !baselineConfirmed else { return }
                if pendingInsetBottom == snapshot.insetBottom {
                    systemInsetBottom = snapshot.insetBottom
                    baselineConfirmed = true
                    appliedTopUp = max(0, dockHeight - snapshot.insetBottom)
                } else {
                    pendingInsetBottom = snapshot.insetBottom
                }
            }
            // The baseline above stops moving once confirmed, so it cannot itself catch a dock that
            // grows — an episode starts playing — while somebody is sitting still on a screen
            // pushed in front of it.
            .onChange(of: dockHeight) { _, newValue in
                guard baselineConfirmed else { return }
                appliedTopUp = max(0, newValue - systemInsetBottom)
            }
    }
}

private struct DockScrollSnapshot: Equatable {
    var reportedY: CGFloat
    var insetBottom: CGFloat
}

// MARK: - Settings in the environment

/// The whole window's size, regardless of what any one pane has been left with.
private struct WindowSizeKey: EnvironmentKey {
    static let defaultValue = CGSize(width: 390, height: 800)
}

extension EnvironmentValues {
    var windowSize: CGSize {
        get { self[WindowSizeKey.self] }
        set { self[WindowSizeKey.self] = newValue }
    }
}

private struct AppSettingsKey: EnvironmentKey {
    static let defaultValue: AppSettings? = nil
}

extension EnvironmentValues {
    var appSettings: AppSettings? {
        get { self[AppSettingsKey.self] }
        set { self[AppSettingsKey.self] = newValue }
    }
}
