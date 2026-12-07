import AVKit
import SwiftData
import SwiftUI

struct NowPlayingView: View {
    /// Leaves the player and opens the show's own page. Supplied by `RootView`,
    /// which owns both the player's presentation and the library's stack.
    var onOpenPodcast: ((Podcast) -> Void)? = nil
    /// Supplied when the player is a column rather than something presented.
    var onClose: (() -> Void)? = nil
    /// Drawn as a column beside the library rather than presented over it.
    var isPanel: Bool = false

    /// Whether the list is scrolled to the very top — the player showing, no
    /// queue pulled into view. Gates the artwork's swipe-to-dismiss: see
    /// `phoneList`.
    @State private var listIsAtTop = true

    /// How far the list has been pulled past its own top, in points, as a positive number.
    @State private var pulledPastTop: Double = 0

    /// How far the list has to be pulled past its top before letting go puts the player away.
    private static let pullToDismiss: Double = 100

    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(LibraryStore.self) private var library
    @Environment(\.appSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Bumped to ask the panel's pager to come back to the queue.
    @State private var panelQueueRequests = 0
    /// Whether the notes outrank the queue this session — set when the panel
    /// pins, true when the queue was empty then.
    @State private var panelNotesFirst = false
    /// Sticks, because whichever of the two somebody wants is a habit rather than
    /// a moment's curiosity.
    @AppStorage("playerShowsClockTimes") private var showsClockTimes = false
    @State private var queueButtonFlash = false

    @State private var showingAudio = false
    /// Which height the audio sheet opens at. Bound rather than left to the detent
    /// set, which always opens at its smallest member however it is ordered — so
    /// this is what actually decides, and it can still be dragged to full height.
    @State private var audioDetent: PresentationDetent = .medium
    @State private var showingSleep = false
    @State private var showingBookmarks = false
    @State private var showingTranscript = false
    @State private var showingStopConfirm = false
    @State private var didLongPress = false
    @State private var mediaPage: Int? = 1
    /// The merged Chapters & Notes sheet, opened from the bottom row on the
    /// phone. The panel still shows the two as pager cards — see `panelPager`.
    @State private var showingNotes = false

    /// Observed rather than fetched: adding a bookmark has to light this button up
    /// straight away, and a fetch result is not watched for changes. A library
    /// holds tens of these, so reading them all and filtering is nothing.
    @Query private var allBookmarks: [Bookmark]

    private var theme: NowPlayingTheme { settings?.nowPlayingTheme ?? .theme }

    /// What the app's own appearance setting resolves to right now. A full-screen
    /// cover is its own presentation context, so `\.colorScheme` here is the
    /// device's rather than the app's — the setting has to be read directly.
    private var resolvedScheme: ColorScheme {
        switch settings?.appearance ?? .system {
        case .system: systemColorScheme
        case .light: .light
        case .dark: .dark
        }
    }

    private var hasChapters: Bool { !player.chapters.isEmpty }
    /// Chapters, artwork, notes — with the artwork in the middle and the page you
    /// always land on. See `pinToArtwork`: a page appearing to the artwork's left
    /// shifts it, and the scroll position has to be restored imperatively.
    private var chaptersPage: Int { 0 }
    private var artworkPage: Int { 1 }
    private var notesPage: Int { 2 }
    /// Everything on this screen is drawn in one colour against the backdrop, so a single value
    /// flips the whole player rather than 30 hardcoded whites.
    private var playerScheme: ColorScheme { theme == .artwork ? .dark : resolvedScheme }

    /// The one colour the whole screen is drawn in. Soft Tint's navy on a light
    /// ground rather than pure black: black over a warm off-white is the one
    /// thing on the page that belongs to no palette.
    private var ink: Color { playerScheme == .light ? Metrics.softTintInk : .white }

    /// The ink used for the transport and the scrubber, pulled back off full contrast.
    private var controlInk: Color {
        settings?.accentPlayerControls ?? false ? accent : plainInk
    }

    /// The accent for whatever this screen actually is.
    private var accent: Color {
        playerScheme == .light ? Metrics.softTintAccent : Metrics.softTintAccentDark
    }

    /// The controls' ink before the accent is applied to it.
    private var plainInk: Color {
        playerScheme == .light ? Metrics.softTintInk.opacity(0.78) : Color.white.opacity(0.82)
    }

    /// The played portion of the scrubber, and nothing else on the track.
    private var progressInk: Color { accent }

    /// The disc behind the play glyph, and the glyph on it.
    private var discFill: Color {
        if settings?.accentPlayerControls ?? false { return accent }
        return playerScheme == .light ? Metrics.softTintInk : .white
    }

    private var discGlyph: Color {
        if settings?.accentPlayerControls ?? false { return .onAppAccent }
        return playerScheme == .light ? .white : Metrics.softTintInk
    }

    /// The chrome behind the small controls: a translucent white surface, a hairline white inner
    /// stroke and a 1–3pt lift.
    private var chromeFill: Color {
        if playerScheme == .light { return .white.opacity(0.55) }
        return .white.opacity(theme == .artwork ? 0.12 : 0.16)
    }

    private var chromeStroke: Color {
        .white.opacity(playerScheme == .light ? 0.9 : 0.2)
    }

    private var chromeShadow: Color {
        .black.opacity(playerScheme == .light ? 0.06 : 0)
    }

    @ViewBuilder
    private var controlCapsule: some View {
        Capsule()
            .fill(chromeFill)
            .overlay { Capsule().strokeBorder(chromeStroke, lineWidth: 0.5) }
            .shadow(color: chromeShadow, radius: 3, y: 1)
    }

    /// The same surface as a circle. Never wrapped in a `.clipShape` — that would
    /// clip the lift away, and on a near-white ground the lift is most of what
    /// makes a near-white button visible.
    @ViewBuilder
    private var controlCircle: some View {
        Circle()
            .fill(chromeFill)
            .overlay { Circle().strokeBorder(chromeStroke, lineWidth: 0.5) }
            .shadow(color: chromeShadow, radius: 3, y: 1)
    }

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                if let episode = player.currentEpisode {
                    // Panel only. The phone passes no `onClose`, so its player is
                    // untouched — it is a sheet, and swiping a sheet down is a
                    // gesture everybody already has.
                    if isPanel { panelHeader }

                    playerBody(episode)
                } else {
                    Spacer()
                    EmptyStateView(
                        symbol: "waveform",
                        title: "Nothing playing",
                        message: "Pick an episode from your library and it will show up here."
                    )
                    Spacer()
                }
            }
        }
        .preferredColorScheme(playerScheme)
        .environment(\.colorScheme, playerScheme)
        // The accent, not the ink.
        .tint(accent)
        .sheet(isPresented: $showingAudio) {
            AudioSheet()
                // Opens large and drags down, like Up Next.
                .presentationDetents([.medium, .large], selection: $audioDetent)
        }
        .sheet(isPresented: $showingSleep) {
            SleepTimerSheet()
        }
        .sheet(isPresented: $showingBookmarks) {
            BookmarksSheet()
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingTranscript) {
            if let episode = player.currentEpisode {
                TranscriptSheet(episode: episode)
            }
        }
        .sheet(isPresented: $showingNotes) {
            if let episode = player.currentEpisode {
                NotesSheet(episode: episode)
            }
        }
    }

    /// The panel's way out.
    private var panelHeader: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)

            // Trailing, against the screen's edge.
            Button(action: close) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 40, height: 40)
                    .background { controlCircle }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Minimise player")
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
    }

    /// Phone only: back chevron and "···", where every other redesigned screen
    /// keeps them. The panel uses `panelHeader` instead — a single chevron is
    /// enough there, and "···" stays down in its own `secondaryRow`.
    private func topBar(_ episode: Episode) -> some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(ink)
                    .frame(width: 40, height: 40)
                    .background { controlCircle }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Minimise player")

            // No label between them any more — it named the state the play button already shows, in
            // the same two words either way ("Now Playing" / "Paused"), and duplicating what a
            // glyph already says is not what this space is for.
            Spacer(minLength: 0)

            PlayerActionsMenu(
                episode: episode,
                ink: ink,
                isLight: playerScheme == .light,
                fill: chromeFill,
                stroke: chromeStroke,
                circular: true,
                onOpenPodcast: onOpenPodcast,
                onShowBookmarks: { showingBookmarks = true },
                onShowTranscript: { showingTranscript = true },
                onLeavePlayer: { close() }
            )
            .equatable()
        }
        .frame(height: 40)
    }

    // MARK: - Layout

    @ViewBuilder
    private func playerBody(_ episode: Episode) -> some View {
        GeometryReader { geo in
            if isPanel {
                panelBody(episode, size: geo.size)
            } else {
                phoneList(episode, size: geo.size)
            }
        }
    }

    /// One scrolling list: the player is its first row, the queue is the rows after it.
    private func phoneList(_ episode: Episode, size: CGSize) -> some View {
        List {
            nowPlayingRow(episode, size: size)
                .frame(width: size.width, height: size.height)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                // The row that is not a queue entry: nothing here reorders or
                // swipes away.
                .moveDisabled(true)
                .deleteDisabled(true)

            if hasQueue {
                queueHeaderRow
                    .listRowInsets(EdgeInsets(top: 20, leading: 26, bottom: 10, trailing: 26))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .moveDisabled(true)
                    .deleteDisabled(true)

                ForEach(player.upNext) { queued in
                    // The same component every episode list in the app already swipes with, already
                    // proven to coexist with a `List`'s own scrolling and its `onMove` — this
                    // screen does not need a gesture of its own to relearn that.
                    SwipeToRemove(
                        title: "Remove",
                        symbol: "minus.circle",
                        tint: .appAccent,
                        action: { player.removeFromQueue(queued) },
                        onTap: { player.play(queued) }
                    ) {
                        queueRow(queued)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 6)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                // Hold, then drag — the same gesture the Up Next tab reorders
                // with, over the same queue.
                .onMove { from, to in
                    var reordered = player.upNext
                    reordered.move(fromOffsets: from, toOffset: to)
                    player.setQueueOrder(reordered)
                }
            }
        }
        .listStyle(.plain)
        // The backdrop shows through rather than the system's own list
        // surface, so the queue reads as more of this screen rather than as a
        // page bolted underneath it.
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        // Gates the artwork's swipe-to-dismiss.
        .onScrollGeometryChange(for: Double.self) { geometry in
            geometry.contentOffset.y - geometry.contentInsets.top
        } action: { _, offset in
            listIsAtTop = offset <= 0.5
            pulledPastTop = max(0, -offset)
        }
        // Committed when the finger lifts, on where the pull is at that moment rather than on how
        // far it ever reached, so pulling back up cancels it the way letting go of anything else
        // half-done does.
        .onScrollPhaseChange { previous, phase in
            guard previous == .interacting, phase != .interacting else { return }
            if pulledPastTop >= Self.pullToDismiss { close() }
        }
        // Pinned above the list rather than scrolling away with it: scrolled down into the queue
        // there was no way back to the chevron or "···" without scrolling up again first.
        .overlay(alignment: .top) {
            topBar(episode)
                .padding(.horizontal, 20)
        }
    }

    /// The player itself, sized to fill the list's first row exactly the way
    /// it used to fill the whole screen — because before there was a queue to
    /// scroll to, that is what it was.
    private func nowPlayingRow(_ episode: Episode, size: CGSize) -> some View {
        // Give the artwork whatever is left after the fixed-height controls,
        // so nothing gets squeezed out on shorter devices.
        let controlsHeight: CGFloat = 360
        // As wide, playing, as the rest of the screen's own content — the same 26pt inset the
        // title, scrubber and time row all take — rather than the fixed 326 this was pinned to
        // before, which left the artwork narrower than the text sitting under it.
        let width = size.width - 52
        // One fixed slot, sized for the playing state, with the paused cover drawing back inside
        // it.
        let slot = min(width, max(size.height - controlsHeight, 140))
        let artSide = player.isPlaying ? slot : slot * (290.0 / 326.0)
#if DEBUG || PERF_LOGGING
        // The cover reaches almost its full size, waits, and then finishes — so what is wanted is
        // every distinct size this asks for, and when.
        let _ = ArtSizeProbe.note(slot: slot, side: artSide, playing: player.isPlaying, size: size)
#endif

        // One stack, not a stack of stacks.
        return VStack(spacing: 0) {
            // Reserves exactly what `topBar` used to occupy here — it is a
            // pinned overlay on the list now, drawn outside the scrolling
            // content entirely. See `phoneList`.
            Color.clear.frame(height: 40)

            Spacer(minLength: 0)

            Color.clear
                .frame(width: slot, height: slot)
                .overlay {
                    ArtworkView(
                        episode: episode,
                        cornerRadius: player.isPlaying ? 26 : 24,
                        maxPixelSize: ArtworkCache.fullPixels,
                        fitsWhole: true
                    )
                    .frame(width: artSide, height: artSide)
                    // Blue-black, not black: `0 34px 60px -22px rgba(15,45,82,.55)` playing, `0
                    // 20px 40px -20px rgba(15,45,82,.4)` paused.
                    .shadow(
                        color: Metrics.softTintShadow.opacity(player.isPlaying ? 0.55 : 0.4),
                        radius: player.isPlaying ? 30 : 20,
                        y: player.isPlaying ? 26 : 16
                    )
                }
                // `.snappy` rather than a long spring, and the reason is its tail.
                .animation(.snappy(duration: 0.32), value: player.isPlaying)
                // `onClose == nil`, not "is the phone": this layout is also what a landscape iPad
                // draws, where `isPanel` is false — see `playerBody`.
                .simultaneousGesture(listIsAtTop ? dismissSwipe(flicksOnly: onClose == nil) : nil)

            Spacer(minLength: 0)

            titleBlock(episode)
                .padding(.horizontal, 26)
                .padding(.top, 6)

            Scrubber(
                ink: controlInk,
                fill: progressInk,
                trackShade: playerScheme == .light ? 0.15 : 0.25,
                value: Binding(
                    get: { player.displayTime },
                    set: { player.displayTime = $0 }
                ),
                upperBound: max(player.duration, 1),
                stopsAt: player.trim.outro > 0 ? player.effectiveEnd : nil,
                onEditingChanged: { player.isScrubbing = $0 }
            )
            .padding(.horizontal, 26)
            // Given below the title rather than taken from above it: the spacer over the title
            // absorbs whatever is added here, so widening this gap lifts the title and leaves the
            // transport where it is.
            .padding(.top, 18)

            timeRow
                .padding(.horizontal, 28)
                .padding(.top, 2)

            transport
                .padding(.top, 6)

            // The slack sits above the row rather than below it, so the controls settle against the
            // bottom of the screen instead of floating with a margin under them.
            Spacer(minLength: 24)

            secondaryRow(episode)
                .padding(.horizontal, 24)
        }
        .frame(width: size.width, height: size.height)
    }

    /// "Up Next" and a way to empty it, above the queue's own rows.
    private var queueHeaderRow: some View {
        HStack {
            Text("Up Next · \(player.upNext.count)")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(ink)

            Spacer(minLength: 12)

            Button("Clear") { player.clearQueue() }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
        }
        .accessibilityElement(children: .combine)
    }

    /// One queued episode: artwork, title, what is left of it. Tapping plays
    /// it; `SwipeToRemove` at the call site owns the tap so a button here
    /// cannot mistake the tail of a swipe for one.
    private func queueRow(_ episode: Episode) -> some View {
        HStack(spacing: 12) {
            ArtworkView(episode: episode, cornerRadius: 8, maxPixelSize: ArtworkCache.rowPixels)
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(episode.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                Text("\(episode.podcastTitle) · \(episode.remainingText)")
                    .font(.caption2)
                    .foregroundStyle(ink.opacity(0.6))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    /// Title, scrubber, transport and the secondary row — the half that reads.
    private func controlColumn(_ episode: Episode, compact: Bool = false) -> some View {
        VStack(spacing: 0) {
            titleBlock(episode)
                .padding(.horizontal, 26)
                .padding(.top, 6)

            Scrubber(
                ink: controlInk,
                fill: progressInk,
                trackShade: playerScheme == .light ? 0.15 : 0.25,
                value: Binding(
                    get: { player.displayTime },
                    set: { player.displayTime = $0 }
                ),
                upperBound: max(player.duration, 1),
                stopsAt: player.trim.outro > 0 ? player.effectiveEnd : nil,
                onEditingChanged: { player.isScrubbing = $0 }
            )
            .padding(.horizontal, 26)
            // Given below the title rather than taken from above it: the spacer
            // over the title absorbs whatever is added here, so widening this gap
            // lifts the title and leaves the transport where it is.
            .padding(.top, 18)

            timeRow
                .padding(.horizontal, 28)
                .padding(.top, 2)

            transport
                .padding(.top, 6)

            // The slack sits above the row rather than below it, so the controls settle against the
            // bottom of the screen instead of floating with a margin under them.
            Spacer(minLength: 24)
                .frame(maxHeight: compact ? 60 : nil)

            secondaryRow(episode)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
    }

    /// Puts the artwork back under the reader after the page list changes.
    private var panelOrder: [Int] {
        var order: [Int] = hasChapters ? [chaptersPage] : []
        order += panelNotesFirst ? [notesPage, artworkPage] : [artworkPage, notesPage]
        return order
    }

    private func pinPanel(_ proxy: ScrollViewProxy) {
        panelNotesFirst = player.upNext.isEmpty
        Task { @MainActor in
            let landing = panelOrder.first ?? notesPage
            proxy.scrollTo(landing, anchor: .center)
            mediaPage = landing
        }
    }

    /// The panel's dots, in the panel's order — the shared row assumes the
    /// phone's fixed order and would light the wrong dot here.
    private var panelDotsRow: some View {
        HStack(spacing: 7) {
            ForEach(panelOrder, id: \.self) { index in
                Circle()
                    .fill(ink.opacity(mediaPage == index ? 0.95 : 0.32))
                    .frame(width: 7, height: 7)
            }
        }
    }

    /// Never interactive, whatever it draws.
    private var backdrop: some View {
        backdropContent.allowsHitTesting(false)
    }

    @ViewBuilder
    private var backdropContent: some View {
        switch theme {
        case .artwork:
            // The artwork is an overlay on a sized base rather than a ZStack
            // sibling: a `.fill` image with no frame proposes an unbounded size
            // and would stretch the whole layout with it.
            Color.black
                .overlay {
                    if let episode = player.currentEpisode {
                        ArtworkView(episode: episode, cornerRadius: 0)
                            .scaleEffect(1.6)
                            .blur(radius: 70, opaque: true)
                            .opacity(0.85)
                            .saturation(1.7)
                    }
                }
                .overlay { shade }
                .clipped()
                .ignoresSafeArea()

        // `.light` and `.dark` are the retired standalone options; a stored value
        // still decoding to either is migrated to `.theme` on read.
        case .theme, .light, .dark:
            // The same view Home draws, rather than a gradient that aims at it.
            AmbientBackground(softTint: Color(hex: 0xdbe6f7))
                .ignoresSafeArea()
        }
    }

    /// Keeps the controls legible over whatever the artwork happens to be.
    private var shade: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.45), location: 0.00),
                .init(color: .black.opacity(0.18), location: 0.24),
                .init(color: .black.opacity(0.20), location: 0.48),
                .init(color: .black.opacity(0.38), location: 0.66),
                .init(color: .black.opacity(0.62), location: 0.82),
                .init(color: .black.opacity(0.88), location: 1.00),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// The panel's layout: artwork pinned above, the cards swiped below it.
    private func panelBody(_ episode: Episode, size: CGSize) -> some View {
        // One width for the cover and the cards, so the column reads as a single stack rather than
        // a picture with something narrower under it.
        let side = min(size.width - 40, max(size.height - 300 - 110, 200) / 2)

        return VStack(spacing: 0) {
            Spacer(minLength: 0).frame(height: 34)

            ArtworkView(
                episode: episode,
                cornerRadius: 20,
                maxPixelSize: ArtworkCache.fullPixels,
                fitsWhole: true
            )
            // Playing, the cover is the full width of the cards below it; paused
            // it draws back a little, the same breath the phone's player takes.
            .frame(width: side, height: side)
            // The same blue-black lift the phone's cover takes. It was added
            // there in the restyle and never reached this one, so the panel's
            // artwork sat flat on the page beside a player that did not.
            .shadow(
                color: Metrics.softTintShadow.opacity(player.isPlaying ? 0.55 : 0.4),
                radius: player.isPlaying ? 30 : 20,
                y: player.isPlaying ? 26 : 16
            )
            .scaleEffect(player.isPlaying ? 1 : 0.94)
            // The same curve as the phone's cover above, and for the same
            // reason — see the note there.
            .animation(.snappy(duration: 0.32), value: player.isPlaying)
            .simultaneousGesture(dismissSwipe(flicksOnly: onClose == nil))

            panelPager(episode, side: side)
                .padding(.top, 26)

            panelDotsRow
                .padding(.top, 10)

            Spacer(minLength: 8)

            controlColumn(episode, compact: true)
        }
        .frame(maxWidth: .infinity)
    }

    private func panelPager(_ episode: Episode, side: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    // Built in priority order, so landing on the first page and
                    // swiping rightward walks the list as ranked.
                    ForEach(panelOrder, id: \.self) { page in
                        Group {
                            switch page {
                            case chaptersPage:
                                ChaptersPage(chapters: player.chapters, side: side, ink: ink)
                            case notesPage:
                                notesCard(episode, side: side)
                            default:
                                queueCard(side: side)
                            }
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(page)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $mediaPage)
            .frame(height: side)
            // The same pinning the phone's pager needs: chapters arrive a second
            // or two in and insert a page to the left, sliding everything across.
            .onAppear { pinPanel(proxy) }
            .onChange(of: hasChapters) { _, _ in pinPanel(proxy) }
            .onChange(of: episode.id) { _, _ in pinPanel(proxy) }
            .onChange(of: panelQueueRequests) { _, _ in
                withAnimation(.snappy(duration: 0.25)) {
                    proxy.scrollTo(artworkPage, anchor: .center)
                    mediaPage = artworkPage
                }
            }
        }
    }

    /// What plays next, as a card of the same size and shape as the others. The
    /// queue's own screens own removing and reordering; this is for seeing, and
    /// for jumping.
    private func queueCard(side: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Up Next")
                    .font(.headline)
                    .foregroundStyle(ink)

                if player.upNext.isEmpty {
                    Text("Nothing queued.")
                        .font(.subheadline)
                        .foregroundStyle(ink.opacity(0.5))
                } else {
                    ForEach(player.upNext) { queued in
                        Button {
                            player.play(queued)
                        } label: {
                            HStack(spacing: 10) {
                                ArtworkView(episode: queued, cornerRadius: 8, maxPixelSize: ArtworkCache.rowPixels)
                                    .frame(width: 38, height: 38)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(queued.title)
                                        .font(.subheadline)
                                        .foregroundStyle(ink)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text(queued.remainingText)
                                        .font(.caption2)
                                        .foregroundStyle(ink.opacity(0.6))
                                        .monospacedDigit()
                                }

                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .frame(width: side, height: side)
        .background(ink.opacity(0.10), in: .rect(cornerRadius: 22))
    }

    private func notesCard(_ episode: Episode, side: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(episode.title)
                    .font(.headline)
                    .foregroundStyle(ink)

                HStack(spacing: 10) {
                    Label(episode.publishedAt.formatted(.dateTime.day().month(.abbreviated).year()), systemImage: "calendar")
                    Label(episode.durationText, systemImage: "clock")
                }
                .font(.caption)
                .foregroundStyle(ink.opacity(0.6))

                Divider()
                    .overlay(ink.opacity(0.2))

                if episode.summary.isEmpty {
                    Text("This episode has no show notes.")
                        .font(.subheadline)
                        .foregroundStyle(ink.opacity(0.5))
                } else {
                    Text(episode.summary)
                        .font(.subheadline)
                        .foregroundStyle(ink.opacity(0.85))
                        .textSelection(.enabled)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .frame(width: side, height: side)
        .background(ink.opacity(0.10), in: .rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(ink.opacity(0.15), lineWidth: 0.5)
        }
        // Blue-black and held back on a light ground: half-opacity pure black
        // was written for the dark artwork backdrop this screen used to default
        // to, and on the warm page it is a grey smudge under the card.
        .shadow(
            color: Metrics.softTintShadow.opacity(playerScheme == .light ? 0.18 : 0.5),
            radius: playerScheme == .light ? 16 : 24,
            y: playerScheme == .light ? 8 : 12
        )
    }

    /// The show's name, then the episode's title.
    private func titleBlock(_ episode: Episode) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // Accent, and left-aligned above the title rather than centred and greyed.
            Button {
                guard let podcast = library.podcast(for: episode) else { return }
                onOpenPodcast?(podcast)
            } label: {
                Text(episode.podcastTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .disabled(onOpenPodcast == nil || library.podcast(for: episode) == nil)
            .accessibilityHint("Opens the podcast")

            Text(episode.title)
                .font(.system(size: 20, weight: .bold))
                .kerning(-0.2)
                .foregroundStyle(ink)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timeRow: some View {
        // Redrawn on the minute while it is showing times of day.
        TimelineView(.everyMinute.pausable(showsClockTimes)) { _ in
            HStack {
                Text(showsClockTimes ? startedAtText : Episode.clockFormatter(player.displayTime))
                Spacer()
                if player.isBuffering {
                    Text("Buffering…")
                } else {
                    Text(showsClockTimes ? endsAtText : player.remainingText)
                }
            }
        }
        // Tapping swaps both readouts for the time of day.
        .padding(.vertical, 10)
        .contentShape(.rect)
        .onTapGesture { showsClockTimes.toggle() }
        .padding(.vertical, -10)
        .accessibilityHint(showsClockTimes ? "Show elapsed and remaining" : "Show start and finish times")
        // Caption rather than caption2: these are the two numbers most often
        // glanced at from a distance — across a room, or with the phone on a desk
        // — and they were the smallest type on the screen.
        .font(.caption.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(plainInk.opacity(0.75))
    }

    /// When this episode would have begun, had it been played straight through at the speed it is
    /// on now.
    private var startedAtText: String {
        clock(Date().addingTimeInterval(-player.displayTime / speed))
    }

    /// When it will finish, at the speed it is on now, allowing for an outro trim.
    private var endsAtText: String {
        let left = max(player.effectiveEnd - player.displayTime, 0)
        return clock(Date().addingTimeInterval(left / speed))
    }

    /// Never zero: `rate` is the chosen speed rather than the transport's, but a
    /// stored value of nonsense would divide a duration into an eternity.
    private var speed: Double { max(player.rate, 0.1) }

    private func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: - Transport

    /// Bare glyphs either side, a filled disc in the middle.
    private var transport: some View {
        HStack(spacing: 30) {
            Button {
                player.skipBackward()
            } label: {
                skipLabel(symbol: "gobackward", seconds: settings?.skipBackInterval ?? 15)
                    .frame(width: 74, height: 74)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)

            Button {
                // The button's action still fires on release after a long
                // press, so swallow that one tap.
                guard !didLongPress else {
                    didLongPress = false
                    return
                }
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(discGlyph)
                    .frame(width: 76, height: 76)
                    .background {
                        Circle()
                            .fill(discFill)
                            .shadow(color: Metrics.softTintInk.opacity(0.5), radius: 12, y: 8)
                    }
                    // The old touch area, kept. The disc is smaller than the bare
                    // glyph's frame was, and a smaller play button is not what
                    // this change is for.
                    .frame(width: 96, height: 88)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // What the header's own label used to say, moved rather than
            // dropped: this button already draws the state, so this is the
            // one place VoiceOver needs to say it too.
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            // Press and hold to wipe the player entirely.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    guard player.hasEpisode else { return }
                    didLongPress = true
                    showingStopConfirm = true
                }
            )
            .accessibilityHint("Touch and hold to stop and clear the queue")
            // Hung off the play button, so the hold and the answer happen in the
            // same place rather than at opposite ends of the screen.
            .stopAndClearConfirmation(
                isPresented: $showingStopConfirm,
                queued: player.upNext.count,
                scheme: playerScheme
            ) {
                player.stopAndClearQueue()
                close()
            }

            Button {
                player.skipForward()
            } label: {
                skipLabel(symbol: "goforward", seconds: settings?.skipForwardInterval ?? 30)
                    .frame(width: 74, height: 74)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
        }
    }

    private func skipLabel(symbol: String, seconds: Int) -> some View {
        SkipGlyph(symbol: symbol, seconds: seconds, glyphSize: 34, numberSize: 10)
            .foregroundStyle(controlInk)
            .frame(width: 72, height: 72)
            .contentShape(.circle)
    }

    // MARK: - Secondary controls

    private func secondaryRow(_ episode: Episode) -> some View {
        // Tight enough to read as a group, loose enough that four 44pt targets
        // do not touch.
        HStack(spacing: isPanel ? 10 : 24) {
            if !isPanel { Spacer(minLength: 0) }

            audioControl
            sleepControl

            // Still the system's own AirPlay picker underneath: it draws its
            // own glyph, which is what this row wants anyway now.
            RoutePickerButton(ink: ink, accent: accent)
                // Sized explicitly on the phone.
                .frame(width: isPanel ? nil : 24, height: isPanel ? nil : 24)
                .modifier(RowSlotShape(isPanel: isPanel, capsule: controlCapsule))

            if isPanel {
                panelQueueButton
                PlayerActionsMenu(
                    episode: episode,
                    ink: ink,
                    isLight: playerScheme == .light,
                    fill: chromeFill,
                    stroke: chromeStroke,
                    onOpenPodcast: onOpenPodcast,
                    onShowBookmarks: { showingBookmarks = true },
                    onShowTranscript: { showingTranscript = true },
                    onLeavePlayer: { close() }
                )
                // Only rebuilt when the episode or the ink changes, rather than
                // on every tick of the clock behind it.
                .equatable()
            } else {
                notesControl
                Spacer(minLength: 0)
            }
        }
    }

    /// Speed and trim behind one button.
    private var audioControl: some View {
        Button {
            showingAudio = true
        } label: {
            Image(systemName: isPanel ? "slider.vertical.3" : "slider.horizontal.3")
                .font(.system(size: isPanel ? 15 : 17, weight: .semibold))
                // Tinted when anything in the sheet is off its default. With the
                // numbers gone this is the only cue left, and it matches how the
                // sleep and bookmark buttons mark theirs.
                .foregroundStyle(isDefaultAudio ? ink : accent)
                .modifier(RowSlotShape(isPanel: isPanel, capsule: controlCapsule))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(audioButtonLabel)
    }

    private var sleepControl: some View {
        Button {
            showingSleep = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: player.sleepTimer == nil ? "moon" : "moon.fill")
                    .font(.system(size: isPanel ? 11 : 16, weight: isPanel ? .bold : .semibold))
                // The one glyph on this row allowed to carry text: a timer
                // counting down is worth reading without opening anything, and
                // it is the only state here that changes on its own.
                if let remaining = player.sleepRemainingText {
                    Text(remaining)
                        .font(isPanel ? .caption.weight(.bold) : .system(size: 12, weight: .semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(player.sleepTimer == nil ? ink : accent)
            .modifier(RowSlotShape(isPanel: isPanel, capsule: controlCapsule))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(player.sleepTimer == nil ? "Sleep timer" : "Sleep timer, \(player.sleepRemainingText ?? "")")
    }

    /// Chapters live inside the same sheet as the notes now, so this is the
    /// one place both are reached from — the label says which of the two the
    /// episode actually has.
    private var notesControl: some View {
        Button {
            showingNotes = true
        } label: {
            Image(systemName: "text.alignleft")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(ink)
                .modifier(RowSlotShape(isPanel: isPanel, capsule: controlCapsule))
        }
        .buttonStyle(.plain)
        // The word said which of the two the episode had; the glyph cannot, so
        // the label carries it instead.
        .accessibilityLabel(hasChapters ? "Chapters and notes" : "Notes")
    }

    /// Panel only: brings the pager back to the queue page, or acknowledges
    /// the tap if it is already there. The phone's own way in is scrolling —
    /// see `phoneList` — and has nothing to do with this button.
    private var panelQueueButton: some View {
        Button {
            if mediaPage == artworkPage {
                withAnimation(.snappy(duration: 0.18)) { queueButtonFlash = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    withAnimation(.snappy(duration: 0.18)) { queueButtonFlash = false }
                }
            } else {
                panelQueueRequests += 1
            }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(hasQueue ? accent : ink)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background { controlCapsule }
                .scaleEffect(queueButtonFlash ? 0.86 : 1)
                .animation(.snappy(duration: 0.2), value: hasQueue)
        }
        .buttonStyle(.plain)
    }

    private var isDefaultSpeed: Bool { abs(player.rate - 1) < 0.01 }

    private var hasQueue: Bool { !player.upNext.isEmpty }

    /// Swipe down on the artwork to put the player away.
    private func dismissSwipe(flicksOnly: Bool) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let down = value.translation.height
                let across = abs(value.translation.width)
                // Half again as far down as sideways, so a diagonal flick between
                // pages never puts the player away.
                guard down > 0, down > across * 1.5 else { return }
                // What the finger was still doing as it left, in points of
                // travel the drag had not covered yet. A pull that has already
                // stopped predicts nothing beyond where it is.
                let fling = value.predictedEndTranslation.height - down
                guard !flicksOnly || fling > 140 else { return }
                close()
            }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private func bookmarks(for episode: Episode) -> [Bookmark] {
        allBookmarks.filter { $0.episodeID == episode.id }
    }

    /// Whether speed and trim are all at their defaults, which is what decides
    /// the button's tint.
    private var isDefaultAudio: Bool {
        let trim = player.trim
        return isDefaultSpeed && trim.intro == 0 && trim.outro == 0
            && !player.voiceEnhancement.isOn && !player.voiceLevelling.isOn
    }

    private var audioButtonLabel: String {
        let trim = player.trim
        var parts = ["Audio", Tuning.formatSpeed(player.rate)]
        if player.voiceEnhancement.isOn {
            parts.append("voice enhancement level \(player.voiceEnhancement.label)")
        }
        if player.voiceLevelling.isOn {
            parts.append("voice levelling level \(player.voiceLevelling.label)")
        }
        if trim.intro > 0 { parts.append("\(trim.intro) second intro trimmed") }
        if trim.outro > 0 { parts.append("\(trim.outro) second outro trimmed") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Scrubber

/// Custom transport bar: an always-visible track that thickens while dragging.
struct Scrubber: View {
    /// Supplied by the player so the track matches whichever background is in use.
    var ink: Color = .white
    /// The played portion. Defaults to the ink, so the track reads as one thing
    /// unless somebody has asked for the accent.
    var fill: Color?
    /// The unplayed remainder, as a fraction of the ink.
    var trackShade: Double = 0.25
    @Binding var value: Double
    var upperBound: Double
    /// Where an outro trim will stop playback, when one is set. Marked on the
    /// track so the trimmed tail is visible before you reach it rather than being
    /// a surprise at the end.
    var stopsAt: Double?
    var onEditingChanged: (Bool) -> Void

    /// Set when a touch has been judged to be going down the screen rather than along the track,
    /// and left set until it lifts.
    @State private var declinedThisTouch = false
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let fraction = upperBound > 0 ? min(max(value / upperBound, 0), 1) : 0
            // 5 at rest, the artboards' `height:5px;border-radius:3px`; 12 under
            // the finger, unchanged.
            let height: CGFloat = isDragging ? 12 : 5

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ink.opacity(trackShade))
                    .frame(height: height)

                // The stretch that will never play, dimmed between the stop and
                // the end of the file.
                if let stopsAt, upperBound > 0, stopsAt < upperBound {
                    let start = min(max(stopsAt / upperBound, 0), 1)
                    Capsule()
                        .fill(ink.opacity(trackShade * 0.5))
                        .frame(width: max(width * (1 - start), 2), height: height)
                        .offset(x: width * start)
                }

                Capsule()
                    .fill(fill ?? ink)
                    .frame(width: max(height, width * fraction), height: height)
            }
            .frame(maxHeight: .infinity)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isDragging)
            // Grow, take the touch area, then give the layout back.
            .padding(.vertical, 11)
            .contentShape(.rect)
            .gesture(
                // Eight points before it engages, not zero.
                DragGesture(minimumDistance: 8)
                    .onChanged { gesture in
                        if !isDragging {
                            guard !declinedThisTouch else { return }
                            // Along the track, or not at all.
                            guard abs(gesture.translation.width) > abs(gesture.translation.height) else {
                                declinedThisTouch = true
                                return
                            }
                            isDragging = true
                            onEditingChanged(true)
                        }
                        let ratio = min(max(gesture.location.x / width, 0), 1)
                        value = ratio * upperBound
                    }
                    .onEnded { _ in
                        declinedThisTouch = false
                        guard isDragging else { return }
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
            .padding(.vertical, -11)
        }
        .frame(height: 26)
    }
}

// MARK: - Speed sheet

/// Speed and trim for whatever is playing.
struct AudioSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    private var podcast: Podcast? {
        player.currentEpisode.flatMap { library.podcast(for: $0) }
    }

    /// Why the controls are greyed out, when they are.
    private var voiceFooter: String? {
        switch player.audioProcessing {
        // Nothing. That both controls take effect immediately is discoverable by
        // moving one, and a line of standing explanation under every visit is the
        // sort of thing that makes a sheet long for no one's benefit.
        case .available: nil
        case .liveStream:
            "This show is delivered as a live stream, which the app cannot process — there is no audio file to work on, only a feed of it. These settings are kept and will apply to any show that is served as a file."
        case .unavailable:
            "This episode's audio could not be read for processing. It will usually work on the next episode; a download rather than a stream is the reliable version."
        }
    }

    /// The trim caveat, and who these settings belong to, in one place.
    private var playbackFooter: String {
        let trim = "The intro skip applies when an episode starts, so it takes effect on the next one you play."
        guard let podcast else { return trim }
        return trim + " Everything here is saved to “\(podcast.title)” only."
    }

    /// Trimming needs the file, not the stream: the pauses are measured before
    /// they are heard.
    private var isDownloaded: Bool { player.currentEpisode?.localFileURL != nil }

    /// What Trim Silence does, and what it has been worth so far.
    private var trimCaption: String {
        guard isDownloaded else {
            return "Needs the episode downloaded — the pauses are measured from the file before they are played."
        }
        guard player.trimSilence else {
            return "Pauses played as recorded."
        }
        // Playing the whole file meanwhile; the trimmed one takes over the moment
        // the map is ready.
        if player.isMeasuringPauses { return "Measuring pauses…" }
        let saved = player.trimmedThisEpisode
        guard saved >= 1 else { return "Shortens pauses." }
        return "Shortens pauses. Saved \(Tuning.formatSaved(saved)) so far."
    }

    /// Says what the chosen level actually does, because "2" on its own is not
    /// something anybody can form an expectation from — and the whole point of
    /// three levels is choosing between them by ear.
    private var enhancementCaption: String {
        switch player.voiceEnhancement {
        case .off: "No filtering."
        case .one: "Cuts rumble and brings consonants forward."
        case .two: "Also thins the low mids, where a muffled voice sits."
        case .three: "More of both. For a distant speaker or a poor room."
        }
    }

    /// Read off the constants rather than written beside them, so retuning a level cannot leave the
    /// caption describing the old one.
    private var levellingCaption: String {
        guard let law = LevellerLaw.forLevel(player.voiceLevelling) else {
            return "Volume left as recorded."
        }
        let percent = Int((law.strength * 100).rounded())
        var caption = "Corrects \(percent)% of the difference between speakers."
        // Tied to how far the level will actually lift rather than to its number,
        // so retuning moves the warning to whichever level has earned it.
        if law.maxBoostDB >= 15 {
            caption += " In a poor recording the noise comes up with them."
        }
        return caption
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VoiceLevelPicker(
                        isEnabled: player.audioProcessing == .available,
                        title: "Voice Enhancement",
                        caption: enhancementCaption,
                        symbol: "waveform",
                        level: Binding(
                            get: { player.voiceEnhancement },
                            set: { player.setVoiceEnhancement($0) }
                        )
                    )

                    VoiceLevelPicker(
                        isEnabled: player.audioProcessing == .available,
                        title: "Voice Levelling",
                        caption: levellingCaption,
                        symbol: "speaker.wave.2",
                        level: Binding(
                            get: { player.voiceLevelling },
                            set: { player.setVoiceLevelling($0) }
                        )
                    )
                } header: {
                    Text("Voice")
                } footer: {
                    if let voiceFooter {
                        Text(voiceFooter)
                    }
                }

                // Speed and trim under one heading.
                Section {
                    SpeedControl(
                        value: Binding(
                            get: { player.rate },
                            set: { player.setRate($0) }
                        ),
                        isCompact: true
                    )

                    TrimRow(
                        intro: Binding(
                            get: { player.trim.intro },
                            set: { player.setTrim(intro: $0, outro: player.trim.outro) }
                        ),
                        outro: Binding(
                            get: { player.trim.outro },
                            set: { player.setTrim(intro: player.trim.intro, outro: $0) }
                        )
                    )

                    SwitchRow(
                        isEnabled: isDownloaded,
                        title: "Trim Silence",
                        caption: trimCaption,
                        symbol: "waveform.path",
                        isOn: Binding(
                            get: { player.trimSilence },
                            set: { player.setTrimSilence($0) }
                        )
                    )
                } header: {
                    Text("Playback")
                } footer: {
                    // Two things worth saying once, rather than a footer each and a row of its own
                    // for the second.
                    Text(playbackFooter)
                }
            }
            .navigationTitle("Audio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}


/// One slot on the secondary row, in two shapes.
private struct RowSlotShape<Capsule: View>: ViewModifier {
    var isPanel: Bool
    var capsule: Capsule

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPanel {
            content
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background { capsule }
        } else {
            content
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
    }
}

// MARK: - Sleep timer sheet

struct SleepTimerSheet: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    /// Seeded from a running timer, so opening the sheet to add ten minutes
    /// starts from what is set rather than from a default.
    @State private var minutes = 30
    /// Measured, because the sheet is two heights: the countdown and the pair of
    /// buttons under it only exist while a timer is running, and a detent sized
    /// for that case leaves a third of the screen empty the rest of the time.
    @State private var contentHeight: CGFloat = 420

    /// Two hours, a minute at a time.
    private let range = Array(1...120)

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if let remaining = player.sleepRemainingText {
                    VStack(spacing: 4) {
                        Text(remaining)
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(player.sleepTimer == .endOfEpisode
                             ? "Pauses when this episode finishes"
                             : "until playback pauses")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }

                // The unit sits beside the wheel rather than on every row, which
                // is how the Clock app reads and keeps the digits large.
                HStack(spacing: 2) {
                    Picker("Minutes", selection: $minutes) {
                        ForEach(range, id: \.self) { value in
                            Text("\(value)")
                                .font(.title3.weight(.medium))
                                .monospacedDigit()
                                .tag(value)
                        }
                    }
                    .pickerStyle(.wheel)
                    .frame(width: 96)

                    Text("min")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .frame(height: 140)

                Button {
                    player.setSleepTimer(.minutes(minutes))
                } label: {
                    Text(isRunningMinutes ? "Set to \(minutes) min" : "Start")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.onAppAccent)
                .padding(.horizontal, 20)

                Button {
                    player.setSleepTimer(.endOfEpisode)
                } label: {
                    Label("End of Episode", systemImage: "text.append")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.glass)
                .foregroundStyle(player.sleepTimer == .endOfEpisode ? Color.appAccent : Color.primary)
                .padding(.horizontal, 20)

                if player.sleepTimer != nil {
                    HStack(spacing: 10) {
                        Button {
                            player.extendSleepTimer(byMinutes: 5)
                        } label: {
                            Label("5 more", systemImage: "plus.circle")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.glass)
                        .disabled(player.sleepTimer == .endOfEpisode)

                        Button(role: .destructive) {
                            player.setSleepTimer(nil)
                        } label: {
                            Label("Off", systemImage: "xmark.circle")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 20)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            .frame(maxWidth: .infinity)
            .navigationTitle("Sleep Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // Plus the navigation bar, which sits outside the measured content.
        .presentationDetents([.height(contentHeight + 56)])
        .presentationDragIndicator(.visible)
        .task {
            if case .minutes(let running) = player.sleepTimer, range.contains(running) {
                minutes = running
            }
        }
    }

    private var isRunningMinutes: Bool {
        if case .minutes = player.sleepTimer { return true }
        return false
    }
}

// MARK: - AirPlay

struct RoutePickerButton: UIViewRepresentable {
    var ink: Color = .white
    /// Handed in already resolved.
    var accent: Color = .accentColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.backgroundColor = .clear
        apply(to: view)
        return view
    }

    // Applied on every update, not only at creation. A colour set once is a
    // colour that cannot follow the accent being changed underneath it.
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        apply(to: uiView)
    }

    private func apply(to view: AVRoutePickerView) {
        view.activeTintColor = UIColor(accent)
        view.tintColor = UIColor(ink)
    }
}


/// Everything that acts on the episode rather than on playback.
private struct ActionsMenuChrome: ViewModifier {
    var fill: Color
    var stroke: Color
    var isLight: Bool
    var circular: Bool

    func body(content: Content) -> some View {
        if circular {
            content
                .frame(width: 40, height: 40)
                .background {
                    Circle()
                        .fill(fill)
                        .overlay { Circle().strokeBorder(stroke, lineWidth: 0.5) }
                        .shadow(color: .black.opacity(isLight ? 0.06 : 0), radius: 3, y: 1)
                }
        } else {
            content
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background {
                    Capsule()
                        .fill(fill)
                        .overlay { Capsule().strokeBorder(stroke, lineWidth: 0.5) }
                        .shadow(color: .black.opacity(isLight ? 0.06 : 0), radius: 3, y: 1)
                }
        }
    }
}

private struct PlayerActionsMenu: View, Equatable {
    /// Compared on what the menu actually draws from — which episode, and the ink it is drawn in.
    static func == (lhs: PlayerActionsMenu, rhs: PlayerActionsMenu) -> Bool {
        lhs.episode.id == rhs.episode.id && lhs.ink == rhs.ink
            && lhs.isLight == rhs.isLight && lhs.fill == rhs.fill
            && lhs.stroke == rhs.stroke && lhs.circular == rhs.circular
    }

    var episode: Episode
    var ink: Color
    /// Passed rather than read: the player's scheme is not the environment's when
    /// the backdrop is artwork, and this button has to match the row it sits in.
    var isLight: Bool
    /// As does its fill, which is thinner over artwork than over a flat theme.
    var fill: Color
    /// And the hairline inside it, which is what carries the edge at 55% white.
    var stroke: Color
    /// A 40pt disc in the phone's top bar, where it has to match the chevron
    /// opposite it; a 38pt capsule in the panel's secondary row, where it has to
    /// match the four controls beside it.
    var circular: Bool = false
    var onOpenPodcast: ((Podcast) -> Void)?
    var onShowBookmarks: () -> Void
    var onShowTranscript: () -> Void
    var onLeavePlayer: () -> Void

    @Environment(PlayerEngine.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Query private var allBookmarks: [Bookmark]

    /// Looked up once per episode rather than inside the menu's body, where it was
    /// a database fetch running on every rebuild.
    @State private var podcast: Podcast?

    private var hasBookmarks: Bool {
        allBookmarks.contains { $0.episodeID == episode.id }
    }

    @State private var isShowing = false

    var body: some View {
        // Circular is the top bar, hard against the trailing edge, and that placement is exactly
        // what broke the popover: `.rect(.bounds)` anchors to this view's own bounds, and centring
        // a 240pt list of actions on a 40pt circle 20pt from the edge…
        Group {
            if circular {
                ZStack(alignment: .trailing) {
                    Color.clear
                        .frame(width: 260, height: 40)
                        .allowsHitTesting(false)
                    ellipsisButton
                }
            } else {
                ellipsisButton
            }
        }
        // A popover rather than a menu, for the one thing a menu will not do: say where it goes.
        .popover(isPresented: $isShowing, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            actions.presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel("Episode actions")
        // Synchronously, not in a `.task`.
        .onAppear { podcast = library.podcast(for: episode) }
        .onChange(of: episode.id) { podcast = library.podcast(for: episode) }
    }

    private var ellipsisButton: some View {
        Button {
            // Resolved here as well, in case the appearance lookup has not landed
            // yet. It is one indexed row and the popover is about to draw the row
            // that needs it.
            if podcast == nil { podcast = library.podcast(for: episode) }
            isShowing = true
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(ink)
                .modifier(ActionsMenuChrome(fill: fill, stroke: stroke, isLight: isLight, circular: circular))
        }
        .buttonStyle(.plain)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Done with it, so playback stops — but where the reader is left depends on whether
            // there is anything to go on to.
            row("Mark as Played", symbol: "checkmark.circle") {
                let wasCurrent = player.isCurrent(episode)
                let hasNext = !player.upNext.isEmpty
                if wasCurrent, !hasNext { onLeavePlayer() }

                library.setPlayed(episode, true)

                if wasCurrent {
                    if hasNext { player.playNextInQueue() } else { player.stop() }
                }
            }

            Divider()

            row("Bookmarks", symbol: hasBookmarks ? "bookmark.fill" : "bookmark") {
                onShowBookmarks()
            }

            // Only when the feed carries one. An entry that opens a screen saying
            // there is nothing to read is worse than no entry: it invites the tap
            // every time, and the answer is always the same.
            if TranscriptService.hasTranscript(episode) {
                Divider()
                row("Transcript", symbol: "text.quote") {
                    onShowTranscript()
                }
            }

            if let podcast {
                Divider()
                row("Go to Podcast", symbol: "square.stack") {
                    onOpenPodcast?(podcast)
                }
            }

            if episode.isDownloaded {
                Divider()
                // Unconditional, unlike auto-delete: asking for a file to go is not
                // a retention rule, and playback cannot continue from a file being
                // removed underneath it.
                row("Delete Download", symbol: "trash", isDestructive: true) {
                    let wasCurrent = player.isCurrent(episode)
                    let hasNext = !player.upNext.isEmpty
                    if wasCurrent, !hasNext { onLeavePlayer() }

                    if wasCurrent {
                        if hasNext { player.playNextInQueue() } else { player.stop() }
                    }
                    downloads.deleteFile(for: episode)
                }
            }
        }
        .frame(width: 240)
    }

    private func row(
        _ title: String,
        symbol: String,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            // Closed first. Several of these dismiss the player, and a popover
            // still open over a screen that is leaving stays behind on top of
            // wherever it lands.
            isShowing = false
            action()
        } label: {
            HStack(spacing: 12) {
                Text(title)
                Spacer(minLength: 8)
                Image(systemName: symbol)
            }
            .font(.body)
            .foregroundStyle(isDestructive ? Color.red : Color.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// A schedule that can be switched off without changing its type.
struct PausableSchedule<Base: TimelineSchedule>: TimelineSchedule {
    var base: Base
    var isRunning: Bool

    func entries(from startDate: Date, mode: Mode) -> AnyIterator<Date> {
        guard isRunning else {
            var sent = false
            return AnyIterator {
                defer { sent = true }
                return sent ? nil : startDate
            }
        }
        var iterator = base.entries(from: startDate, mode: mode).makeIterator()
        return AnyIterator { iterator.next() }
    }
}

extension TimelineSchedule {
    func pausable(_ isRunning: Bool) -> PausableSchedule<Self> {
        PausableSchedule(base: self, isRunning: isRunning)
    }
}

/// One setting as a plain switch, with a line saying what it does.
private struct SwitchRow: View {
    /// False where the setting cannot apply. Greyed rather than hidden, for the
    /// same reason as the pickers: a control that vanishes reads as a feature
    /// that was removed, and the caption says why.
    var isEnabled: Bool = true
    var title: String
    var caption: String
    var symbol: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol)
                        .foregroundStyle(Color.appAccent)
                }
            }
            .disabled(!isEnabled)

            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .opacity(isEnabled ? 1 : 0.5)
        // The caption changes height as it measures and as it saves, and without
        // this the rows under it jump.
        .animation(.snappy(duration: 0.2), value: caption)
    }
}

/// One voice treatment as Off / 1 / 2 / 3, with a line saying what the choice does.
private struct VoiceLevelPicker: View {
    /// False where the episode cannot be processed at all. Greyed rather than
    /// hidden: a control that vanishes reads as a feature that was removed, and
    /// the reason belongs in the footer where there is room for it.
    var isEnabled: Bool = true
    var title: String
    var caption: String
    var symbol: String
    @Binding var level: AudioLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The name on its own line, the control under it.
            label
                .fixedSize(horizontal: false, vertical: true)
            picker

            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .opacity(isEnabled ? 1 : 0.5)
        // The caption changes height between levels, and without this the control
        // and everything under it jump the instant a segment is tapped — while the
        // thumb is still on the screen.
        .animation(.snappy(duration: 0.2), value: caption)
    }

    private var label: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(Color.appAccent)
        }
    }

    private var picker: some View {
        Picker(title, selection: $level) {
            ForEach(AudioLevel.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(!isEnabled)
    }
}
