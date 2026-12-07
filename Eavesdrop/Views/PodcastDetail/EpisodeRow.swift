import SwiftUI
import UIKit

struct EpisodeRow: View {
    var episode: Episode
    /// Shown in playlists and downloads where episodes come from many podcasts.
    var showsArtwork: Bool = false
    var showsPodcastName: Bool = false
    /// Off in Latest, where the list is already grouped under a day heading and
    /// "Yesterday" on every card only crowds out the rest of the line.
    var showsDate: Bool = true
    /// Lets the list starting playback decide what happens to the queue — a row
    /// on its own has no idea what it is a row *of*. Without one, playing an
    /// episode is just that and the queue is left alone.
    var onPlay: ((Episode) -> Void)? = nil
    /// Hides everything that changes what is in the library rather than what is in the queue:
    /// adding, removing from Added, downloading and deleting.
    var hidesLibraryActions: Bool = false
    /// Draws the show's cover rather than the episode's own art.
    var usesPodcastArtwork: Bool = false
    /// How to leave for the show's own page, where that is somewhere to go.
    var openPodcast: ((Podcast) -> Void)? = nil
    /// How to reach the episode's own detail page — its hero, full notes and extra actions the
    /// shelf doesn't carry.
    var onOpenEpisode: ((Episode) -> Void)? = nil

    /// Which episode in this list is open, if any — owned by the list, not by the row.
    var onDismiss: (() -> Void)? = nil

    var expanded: Binding<String?> = .constant(nil)
    /// Called after an action that can take the episode off the shelf — Remove,
    /// Delete Download — so a list showing the shelf can let it leave with an
    /// animation instead of waiting to be rebuilt around it.
    var onShelfChange: ((Episode) -> Void)? = nil
    /// Off where the host already draws a card around the row — the wide
    /// window's Latest card does, and a card inside a card is two edges saying
    /// the same thing.
    var drawsCard: Bool = true

    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(\.colorScheme) private var colorScheme

    /// Collapsed by default — artwork, meta line, two-line title.
    private var isExpanded: Bool { expanded.wrappedValue == episode.id }

    /// Started, but not finished. The state the row draws a bar for.
    private var isInProgress: Bool { episode.hasStarted && !episode.isPlayed }

    /// Whether this row is the episode the player currently has loaded.
    private var isCurrent: Bool { player.currentEpisode?.id == episode.id }

    /// How far through to draw the bar, live for the loaded episode.
    private var fraction: Double {
        isCurrent ? player.progressFraction : episode.progressFraction
    }

    /// The same, for the words beside the bar.
    private var remaining: String {
        guard isCurrent, episode.duration > 0 else { return episode.remainingText }
        return Episode.durationFormatter(max(episode.duration - player.displayTime, 0)) + " left"
    }

    /// A list mixing shows leads with the show; a show's own page leads with
    /// the episode, because every row on it is the same show.
    private var metaLeads: Bool { showsPodcastName && !episode.podcastTitle.isEmpty }

    var body: some View {
#if DEBUG || PERF_LOGGING
        let _ = RowCost.built()
#endif
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                if showsArtwork {
                    // The cover is the show, so tapping it goes to the show. In a
                    // list that mixes podcasts it is the only part of the row that
                    // is about the podcast rather than about the episode.
                    if let podcast {
                        Button {
                            openPodcast?(podcast)
                        } label: {
                            artwork
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Go to \(episode.podcastTitle)")
                    } else {
                        artwork
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    // The show above the title where a list mixes shows, and the date, number and
                    // length below it — the same place they sit on a podcast's own page.
                    if metaLeads { showLine }
                    title
                    metaLine

                    // Under the line, not instead of it: starting an episode
                    // used to swap the date, number and length for the bar.
                    if isInProgress { progressLine.padding(.top, 2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                stateDisc
            }

            if isExpanded {
                if !episode.summary.isEmpty {
                    summaryText
                }

                shelf
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, drawsCard ? 12 : 0)
        .padding(.horizontal, drawsCard ? 14 : 0)
        // Every row is a card now, opened or not — the list is a column of objects rather than a
        // ruled table, which is what stops a played row from reading as a greyed-out version of the
        // page itself.
        .modifier(EpisodeCardSurface(
            isOn: drawsCard,
            opacity: isExpanded ? 0.92 : (episode.isPlayed ? 0.4 : 0.6),
            // Always a card, expanded or not.
            elevated: true
        ))
        .contentShape(.rect)
        .onTapGesture {
            withAnimation(.snappy(duration: 0.24)) {
                expanded.wrappedValue = isExpanded ? nil : episode.id
            }
        }
        // Asked for, not copied.
        .task(id: showColourKey) { await ArtworkColour.shared.prepare(showColourKey) }
        // Given a preview of its own, rather than letting the system lift the row itself.
        .contextMenu {
            menu
        } preview: {
            EpisodePreview(episode: episode)
        }
    }

    /// The cover to take the show's colour from. Nil where the row doesn't
    /// name a show, so no work is started for a list that wouldn't show it.
    private var showColourKey: URL? {
        guard metaLeads else { return nil }
        return library.podcast(for: episode)?.artworkImageURL
    }

    /// The show's own colour, for the name on the meta line — so a list mixing
    /// shows is striped by show rather than by one accent repeated down the
    /// page. The app's accent until the cover has been read.
    private var showColour: Color {
        guard let hero = ArtworkColour.shared.colour(for: showColourKey) else { return Color.appAccent }
        return colorScheme == .dark ? lifted(hero) : hero
    }

    /// The cover's hue at a lightness that can be read on a dark card.
    private func lifted(_ colour: Color) -> Color {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(colour).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return Color.appAccent
        }
        return Color(hue: hue, saturation: min(saturation, 0.55), brightness: 0.82)
    }

    @ViewBuilder
    private var artwork: some View {
        if usesPodcastArtwork {
            ArtworkView(podcastFor: episode, cornerRadius: Metrics.softTintRowArtworkRadius, maxPixelSize: ArtworkCache.rowPixels)
                .frame(width: 56, height: 56)
        } else {
            ArtworkView(episode: episode, cornerRadius: Metrics.softTintRowArtworkRadius, maxPixelSize: ArtworkCache.rowPixels)
                .frame(width: 56, height: 56)
        }
    }

    /// The show this episode belongs to, where the row is allowed to go there.
    private var podcast: Podcast? {
        guard openPodcast != nil else { return nil }
        return library.podcast(for: episode)
    }

    // MARK: - Text

    private var title: some View {
        Text(episode.title)
            // One size, opened or not.
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            // Wrap, then truncate. Without this the title beside the state disc
            // resolves its height before its width and takes one line with an
            // ellipsis where two lines were available.
            .fixedSize(horizontal: false, vertical: true)
            // #14141A rather than `.primary`, which is pure black. On a cool
            // near-white ground full black is the one thing on the row with no
            // colour in it at all.
            .foregroundStyle(episode.isPlayed ? Metrics.rowMeta(colorScheme) : Metrics.rowTitle(colorScheme))
    }

    /// The show's name alone, in its own colour — the line a list of several
    /// shows is scanned by. Everything else about the episode is on the line
    /// under the title.
    private var showLine: some View {
        HStack(spacing: 6) {
            Text(episode.podcastTitle)
                .layoutPriority(1)
                .lineLimit(1)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(showColour)
        .opacity(episode.isPlayed ? 0.5 : 1)
    }

    /// The notes, two lines of them. A teaser only: the way to the episode's own
    /// page is the info button on the shelf, not a tap on this.
    private var summaryText: some View {
        Text(episode.summary)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "{date} · {duration}", with "· Played" appended once it is. On a show's
    /// own page this sits under the title, where the title is what identifies
    /// the row and the date is what qualifies it.
    private var metaLine: some View {
        HStack(spacing: 6) {
            if showsDate {
                Text(episode.publishedText)
            }

            if let season = episode.seasonNumber, let number = episode.episodeNumber {
                if showsDate { separator }
                Text("S\(season)E\(number)")
            } else if let number = episode.episodeNumber {
                if showsDate { separator }
                Text("Ep \(number)")
            }

            if showsDate || episode.episodeNumber != nil { separator }
            Text(durationSuffix)
                .monospacedDigit()

            DownloadMark(episode: episode)
                .foregroundStyle(Color.appAccent)

            if episode.isExplicit {
                Image(systemName: "e.square.fill")
            }
        }
        .font(.system(size: 12, weight: .semibold))
        // #6F6F74 — a true mid grey. `.secondary` is a blue-grey the system
        // picks and it sat oddly against a ground already carrying the blue.
        .foregroundStyle(Metrics.rowMeta(colorScheme))
        .lineLimit(1)
    }

    /// The length, and whether it has been heard. `remainingText` answers
    /// "Played" on its own for a finished episode, which loses the length —
    /// the two facts are separate and the row shows both.
    private var durationSuffix: String {
        episode.isPlayed ? "\(episode.durationText) · Played" : episode.durationText
    }

    /// A short bar and the time left, in the accent — the one place a number
    /// is worth colouring, because it is the only part of the row that changes
    /// while you are listening.
    private var progressLine: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 64, height: 3)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.appAccent)
                        .frame(width: 64 * min(max(fraction, 0), 1), height: 3)
                }
                // Shown, not announced: it restates the time written beside it, and at 3pt tall it
                // is an element far under the minimum hit area.
                .accessibilityHidden(true)

            Text(remaining)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.appAccent)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private var separator: some View {
        Text("·")
    }

    // MARK: - State disc

    /// Flush right, and the row's play button. Collapsed it is a quiet disc
    /// that says what state the episode is in; opened it becomes the solid ink
    /// one, because an opened card is the one the reader is deciding about.
    private var stateDisc: some View {
        Button {
            if player.isPlaying(episode) {
                player.pause()
            } else {
                startPlayback()
            }
        } label: {
            ZStack {
                Circle().fill(discFill)
                Image(systemName: discSymbol)
                    .font(.system(size: isExpanded ? 15 : 13, weight: .semibold))
                    .foregroundStyle(discGlyph)
                    .contentTransition(.symbolEffect(.replace))
                    // Optical centring: a triangle's mass sits left of its box.
                    .offset(x: discSymbol == "play.fill" ? 1 : 0)
            }
            .frame(width: isExpanded ? 40 : 36, height: isExpanded ? 40 : 36)
            // Drawn at the mockup's size, tapped at the 44 the accessibility
            // audit asks for; the negative inset keeps the visible disc where
            // the card's own padding puts it.
            .frame(width: 44, height: 44)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .padding(.trailing, -4)
        .accessibilityLabel(discLabel)
    }

    private var discSymbol: String {
        if player.isPlaying(episode) { return "pause.fill" }
        if episode.isPlayed, !isExpanded { return "checkmark" }
        return "play.fill"
    }

    private var discLabel: String {
        if player.isPlaying(episode) { return "Pause" }
        if episode.isPlayed { return "Play again" }
        return episode.hasStarted ? "Resume" : "Play"
    }

    /// The surface blue at 7%, not black at 8%. On the cool ground a grey disc
    /// is the one circle on the page that belongs to no palette; tinted with
    /// the same blue as the shadows it sits among, it belongs.
    private var discFill: Color {
        if isExpanded { return Metrics.filledControl(colorScheme) }
        if colorScheme == .dark { return Color.primary.opacity(episode.isPlayed ? 0.05 : 0.08) }
        return Metrics.softTintControlFill.opacity(episode.isPlayed ? 0.6 : 1)
    }

    private var discGlyph: Color {
        if isExpanded { return Metrics.filledControlGlyph(colorScheme) }
        if colorScheme == .dark {
            return episode.isPlayed ? Color.primary.opacity(0.35) : Color.primary
        }
        return episode.isPlayed
            ? Metrics.softTintControlGlyph.opacity(0.35)
            : Metrics.softTintControlGlyph
    }


    // MARK: - Shelf

    /// The one-line shelf a tap reveals: the things done to an episode most often, each a glyph,
    /// and a menu for the rest.
    private var shelf: some View {
        HStack(spacing: 8) {
            shelfButton("text.line.first.and.arrowtriangle.forward", accessibility: "Play Next") {
                player.enqueue(episode, next: true)
            }
            shelfButton("text.append", accessibility: "Play Last") {
                player.enqueue(episode)
            }

            if !hidesLibraryActions {
                shelfButton(
                    episode.isAdded ? "minus" : "plus",
                    accessibility: episode.isAdded ? "Remove from Added" : "Add"
                ) {
                    library.setAdded(episode, !episode.isAdded)
                    onShelfChange?(episode)
                }
            }

            shelfButton(
                episode.isPlayed ? "arrow.counterclockwise" : "checkmark",
                accessibility: episode.isPlayed ? "Mark as Unplayed" : "Mark as Complete"
            ) {
                library.setPlayed(episode, !episode.isPlayed)
            }

            if let onOpenEpisode {
                shelfButton("info", accessibility: "Episode details") {
                    onOpenEpisode(episode)
                }
            }

            overflowMenu
        }
    }

    /// A glyph on a pill, sharing the row's width with the others.
    private func shelfButton(
        _ symbol: String,
        accessibility: String,
        action: @escaping () -> Void
    ) -> some View {
        ShelfGlyphButton(symbol: symbol, accessibility: accessibility, action: action)
    }

    /// What did not earn a button: the download, the way to the show, and the
    /// two bulk changes to played state.
    private var overflowMenu: some View {
        Menu {
            if !hidesLibraryActions {
                if episode.isDownloaded {
                    Button("Delete Download", systemImage: "trash", role: .destructive) {
                        downloads.deleteFile(for: episode)
                        onShelfChange?(episode)
                    }
                } else if downloads.isActive(episode) {
                    Button("Cancel Download", systemImage: "xmark.circle") {
                        downloads.cancel(episode)
                    }
                } else if episode.downloadStatus == .paused {
                    Button("Resume Download", systemImage: "play.circle") {
                        downloads.resume(episode)
                    }
                } else {
                    Button("Download", systemImage: "arrow.down.circle") {
                        downloads.download(episode, allowCellular: settings?.allowCellularDownloads ?? false, jumpQueue: true)
                    }
                }
            }

            if let podcast, let openPodcast {
                Button("Go to Podcast", systemImage: "square.stack") { openPodcast(podcast) }
            }

            // The shelf's two queue buttons only ever put it somewhere in the
            // line; taking it out of the line lives here.
            if episode.isInQueue {
                Button("Remove from Up Next", systemImage: "minus.circle", role: .destructive) {
                    player.removeFromQueue(episode)
                }
            }

            Divider()

            Button("Mark This and Older as Played", systemImage: "checkmark.circle.fill") {
                Task { await library.markPlayedUpTo(episode) }
            }

            if episode.hasStarted {
                Button("Restart from Beginning", systemImage: "gobackward") {
                    episode.playbackPosition = 0
                    library.save()
                    if player.isCurrent(episode) { player.seek(to: 0) }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.softTintShelfSecondary)
        .accessibilityLabel("More")
    }

    private func startPlayback() {
        if let onPlay {
            onPlay(episode)
        } else {
            player.play(episode)
        }
    }

    // MARK: - Context menu

    @ViewBuilder
    private var menu: some View {
        Button("Play Now", systemImage: "play.fill") { startPlayback() }
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { player.enqueue(episode, next: true) }
        Button("Play Last", systemImage: "text.append") { player.enqueue(episode) }

        Divider()

        if let onOpenEpisode {
            Button("View Episode", systemImage: "doc.text") { onOpenEpisode(episode) }
        }

        if let podcast, let openPodcast {
            Button("Go to Podcast", systemImage: "square.stack") { openPodcast(podcast) }
        }

        if let onDismiss {
            Button("Dismiss from Latest", systemImage: "minus.circle") { onDismiss() }
        }

        if onOpenEpisode != nil || onDismiss != nil || (podcast != nil && openPodcast != nil) {
            Divider()
        }

        if !hidesLibraryActions {
            Button(
                episode.isAdded ? "Remove from Added" : "Add",
                systemImage: episode.isAdded ? "minus.circle" : "plus.circle"
            ) {
                library.setAdded(episode, !episode.isAdded)
                onShelfChange?(episode)
            }
        }

        Button(
            episode.isPlayed ? "Mark as Unplayed" : "Mark as Complete",
            systemImage: episode.isPlayed ? "circle" : "checkmark.circle"
        ) {
            library.setPlayed(episode, !episode.isPlayed)
        }

        // "Older" rather than "above": the same command has to mean the same
        // thing whichever way the list happens to be sorted.
        Button("Mark This and Older as Played", systemImage: "checkmark.circle.fill") {
            Task { await library.markPlayedUpTo(episode) }
        }

        if episode.hasStarted {
            Button("Restart from Beginning", systemImage: "gobackward") {
                episode.playbackPosition = 0
                library.save()
                if player.isCurrent(episode) { player.seek(to: 0) }
            }
        }

        Divider()

        if !hidesLibraryActions {
            if episode.isDownloaded {
                Button("Delete Download", systemImage: "trash", role: .destructive) {
                    downloads.deleteFile(for: episode)
                    onShelfChange?(episode)
                }
            } else if downloads.isActive(episode) {
                Button("Cancel Download", systemImage: "xmark.circle") {
                    downloads.cancel(episode)
                }
            } else {
                Button("Download", systemImage: "arrow.down.circle") {
                    downloads.download(episode, allowCellular: settings?.allowCellularDownloads ?? false, jumpQueue: true)
                }
            }
        }

        if episode.isInQueue {
            Button("Remove from Queue", systemImage: "minus.circle") {
                player.removeFromQueue(episode)
            }
        }
    }
}

/// One glyph button on the shelf, answering a tap two ways: the pill darkens and sinks while the
/// finger is down (the button style) and — if Haptic Feedback is on — a light tap is felt.
private struct ShelfGlyphButton: View {
    var symbol: String
    var accessibility: String
    var action: () -> Void

    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.softTintShelfSecondary)
        .haptic(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(accessibility)
    }
}

/// The card behind a row, where the row is drawing its own.
private struct EpisodeCardSurface: ViewModifier {
    var isOn: Bool
    var opacity: Double
    var elevated: Bool

    func body(content: Content) -> some View {
        if isOn {
            content.softTintCard(opacity: opacity, radius: Metrics.episodeCardRadius, elevated: elevated)
        } else {
            content
        }
    }
}

/// What a context menu lifts, instead of the row itself.
struct EpisodePreview: View {
    var episode: Episode

    /// A short strip, not a card.
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(episode: episode, cornerRadius: 10, maxPixelSize: ArtworkCache.thumbnailPixels)
                .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 3) {
                Text(episode.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                Text(episode.podcastTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 280)
        .padding(12)
    }
}

/// The download mark on a row: a ring that fills as the file comes down, and the filled arrow once
/// it is here.
private struct DownloadMark: View {
    var episode: Episode

    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        // `active` and `waiting` are the observable signals for *whether* there is a transfer, and
        // this row depends on those.
        if let box = downloads.progressBox(for: episode) {
            DownloadRing(box: box)
                .accessibilityLabel("Downloading")
        } else if downloads.isWaiting(episode) || episode.downloadStatus == .queued {
            DownloadRing(box: nil)
                .accessibilityLabel("Waiting to download")
        } else if episode.isDownloaded {
            Image(systemName: "arrow.down.circle.fill")
                // The symbol name is what VoiceOver reads otherwise, and
                // "arrow down circle fill" is not the fact this mark carries.
                .accessibilityLabel("Downloaded")
        }
    }
}

/// A ring that fills as the transfer does, and turns while it waits its turn.
private struct DownloadRing: View {
    /// Nil while the episode is queued behind another transfer, which has no
    /// fraction to draw yet.
    var box: ProgressBox?

    @State private var turning = false

    private static let width: CGFloat = 1.6

    private var fraction: Double? {
        guard let box, !box.value.isIndeterminate else { return nil }
        return box.value.fractionCompleted
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(lineWidth: Self.width)
                .opacity(0.25)

            if let fraction {
                Circle()
                    // A round cap draws nothing at all from a zero-length trim, so a transfer that
                    // has just started would show an empty track.
                    .trim(from: 0, to: max(0.03, min(fraction, 1)))
                    .stroke(style: StrokeStyle(lineWidth: Self.width, lineCap: .round))
                    // From twelve rather than three, so a part-filled ring reads
                    // as a gauge rather than as an arbitrary arc.
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.25), value: fraction)
            } else {
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(style: StrokeStyle(lineWidth: Self.width, lineCap: .round))
                    .rotationEffect(.degrees(turning ? 360 : 0))
                    .task {
                        withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) {
                            turning = true
                        }
                    }
            }
        }
        .frame(width: 11, height: 11)
    }
}
