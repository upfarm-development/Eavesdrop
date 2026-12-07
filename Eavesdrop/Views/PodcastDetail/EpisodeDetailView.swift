import SwiftUI

struct EpisodeDetailView: View {
    var episode: Episode
    /// Shuts the iPad's side panel, when this page *is* the panel's root.
    var onClosePanel: (() -> Void)? = nil

    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(LibraryStore.self) private var library
    @Environment(\.appSettings) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    /// The wash at the top of the page: the show's own cover colour, once it has been read.
    @State private var wash = Color(hex: 0xdbe6f7)

    private var podcast: Podcast? { library.podcast(for: episode) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topBar
                hero
                actions

                if episode.hasStarted {
                    progressCard
                }

                if !episode.summary.isEmpty {
                    notesCard
                }

                details
            }
            // The episode-list gutter, not the narrower one: this page's cards
            // carry their own padding and at 16 they read as edge-to-edge.
            .padding(.horizontal, Metrics.softTintGutter)
            .padding(.bottom, 30)
        }
        .background { AmbientBackground(softTint: wash) }
        // Same as the podcast page: a pushed page has to report its own
        // scroll or the dock never folds over it.
        .reportsScrollToDock()
        .scrollEdgeEffectStyle(.soft, for: .top)
        // No bar.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: podcast?.artworkImageURL) { await resolveWash() }
    }

    /// The cover's colour, at a lightness ink can be read across.
    private func resolveWash() async {
        guard let url = podcast?.artworkImageURL else { return }
        await ArtworkColour.shared.prepare(url)
        guard let hero = ArtworkColour.shared.colour(for: url) else { return }
        wash = SoftTintWash.pale(hero)
    }

    // MARK: - Chrome

    /// Back and "···" as the two chips every other Soft Tint detail page draws,
    /// at the same 40pt on the same 0.55 card.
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
                overflowMenuContent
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

    /// Out of here, by whichever route this page was reached.
    private func leave() {
        if let onClosePanel {
            onClosePanel()
        } else {
            dismiss()
        }
    }

    @ViewBuilder
    private var overflowMenuContent: some View {
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            player.enqueue(episode, next: true)
        }
        Button("Add to Up Next", systemImage: "text.line.last.and.arrowtriangle.forward") {
            player.enqueue(episode)
        }
        Divider()
        Button(
            episode.isPlayed ? "Mark as Unplayed" : "Mark as Played",
            systemImage: episode.isPlayed ? "circle" : "checkmark.circle"
        ) {
            library.setPlayed(episode, !episode.isPlayed)
        }
        if episode.playbackPosition > 0 {
            Button("Restart from Beginning", systemImage: "gobackward") {
                episode.playbackPosition = 0
                library.save()
                if player.isCurrent(episode) { player.seek(to: 0) }
            }
        }
        if let url = URL(string: episode.audioURL) {
            Divider()
            ShareLink(item: url) {
                Label("Share Audio Link", systemImage: "square.and.arrow.up")
            }
        }
    }

    // MARK: - Hero

    /// A thumbnail beside the details rather than a banner above them.
    private var hero: some View {
        // Top-aligned, against a column that is now reliably taller than it.
        HStack(alignment: .top, spacing: 14) {
            ArtworkView(episode: episode, cornerRadius: Metrics.softTintTileRadius)
                .frame(width: 92, height: 92)
                .shadow(color: Metrics.softTintShadow.opacity(colorScheme == .dark ? 0.5 : 0.22), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 6) {
                if !episode.podcastTitle.isEmpty {
                    Text(episode.podcastTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(showColour)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text(episode.publishedAt.formatted(.dateTime.day().month(.wide).year()))
                    if let season = episode.seasonNumber, let number = episode.episodeNumber {
                        Text("· S\(season)E\(number)")
                    }
                    if episode.isExplicit {
                        Image(systemName: "e.square.fill")
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

                Text(episode.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Metrics.adaptiveInk)

                // Wraps rather than truncates: sharing its width with the
                // thumbnail, three labels no longer always fit on one line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { statusLabels }
                    VStack(alignment: .leading, spacing: 3) { statusLabels }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var statusLabels: some View {
        Label(episode.durationText, systemImage: "clock")
        if episode.isDownloaded {
            Label("Downloaded", systemImage: "arrow.down.circle.fill")
        } else {
            Label("Streaming", systemImage: "antenna.radiowaves.left.and.right")
        }
        if episode.isPlayed {
            Label("Played", systemImage: "checkmark.circle.fill")
        }
    }

    /// The show's own colour for its name, as the episode lists draw it — so a
    /// show is the same colour wherever it is named. The app's accent until the
    /// cover has been read.
    private var showColour: Color {
        guard let hero = ArtworkColour.shared.colour(for: podcast?.artworkImageURL) else {
            return Color.appAccent
        }
        return colorScheme == .dark ? lifted(hero) : hero
    }

    /// The cover's hue at a lightness that can be read on a dark page.
    private func lifted(_ colour: Color) -> Color {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(colour).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return Color.appAccent
        }
        return Color(hue: hue, saturation: min(saturation, 0.66), brightness: 0.78)
    }

    // MARK: - Actions

    /// The same shelf the episode cards carry, at the same 42pt: this page is
    /// one tap away from a list of those, and two different sets of buttons for
    /// the same four actions is two things to learn.
    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                if player.isPlaying(episode) {
                    player.pause()
                } else {
                    player.play(episode)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: player.isPlaying(episode) ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                    Text(player.isPlaying(episode) ? "Pause" : (episode.hasStarted ? "Resume" : "Play"))
                        .lineLimit(1)
                }
                // Takes the slack, so the row reads as one primary action with
                // three qualifiers rather than four equal buttons.
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.softTintShelf)

            Menu {
                Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    player.enqueue(episode, next: true)
                }
                Button("Play Last", systemImage: "text.append") {
                    player.enqueue(episode)
                }
                if episode.isInQueue {
                    Divider()
                    Button("Remove from Queue", systemImage: "minus.circle", role: .destructive) {
                        player.removeFromQueue(episode)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if episode.isInQueue {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                    }
                    Text("Up Next")
                }
                .fixedSize()
            }
            .buttonStyle(.softTintShelfSecondary)
            .accessibilityLabel("Add to queue")

            Button {
                library.setAdded(episode, !episode.isAdded)
            } label: {
                Image(systemName: episode.isAdded ? "checkmark" : "plus")
                    .font(.system(size: 13, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 16)
            }
            .buttonStyle(.softTintShelfSecondary)
            .accessibilityLabel(episode.isAdded ? "Remove from added" : "Add")

            Button {
                if episode.isDownloaded {
                    downloads.deleteFile(for: episode)
                } else if downloads.isActive(episode) {
                    downloads.cancel(episode)
                } else {
                    downloads.download(episode, allowCellular: settings?.allowCellularDownloads ?? false, jumpQueue: true)
                }
            } label: {
                Group {
                    if downloads.isActive(episode) {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: episode.isDownloaded ? "trash" : "arrow.down")
                            .font(.system(size: 13, weight: .bold))
                    }
                }
                .frame(width: 16)
            }
            .buttonStyle(.softTintShelfSecondary)
            .accessibilityLabel(episode.isDownloaded ? "Delete download" : "Download")
        }
    }

    // MARK: - Cards

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(Episode.clockFormatter(episode.playbackPosition))
                Spacer()
                Text(episode.remainingText)
            }
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)

            // The time left is written beside it.
            Capsule()
                .fill(Color.primary.opacity(0.12))
                .frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(Color.appAccent)
                            .frame(width: proxy.size.width * min(max(episode.progressFraction, 0), 1))
                    }
                }
                .accessibilityHidden(true)
        }
        .padding(14)
        .softTintCard(opacity: 0.6, radius: Metrics.softTintCardRadius)
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Episode Notes")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Metrics.adaptiveInk)
            Text(episode.summary)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .softTintCard(opacity: 0.6, radius: Metrics.softTintCardRadius)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Details")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Metrics.adaptiveInk)

            detailRow("Published", episode.publishedAt.formatted(.dateTime.day().month().year().hour().minute()))
            detailRow("Duration", episode.durationText)
            if let downloadedAt = episode.downloadedAt {
                detailRow("Downloaded", downloadedAt.formatted(.relative(presentation: .named)))
            }
            if let played = episode.playedAt {
                detailRow("Finished", played.formatted(.relative(presentation: .named)))
            }
            if let podcast {
                let rules = settings.map { podcast.settings(global: $0) } ?? .fallback
                if rules.skipIntro > 0 || rules.skipOutro > 0 {
                    detailRow("Trim", "\(Tuning.formatSkip(rules.skipIntro)) intro · \(Tuning.formatSkip(rules.skipOutro)) outro")
                }
                detailRow("Speed", Tuning.formatSpeed(rules.playbackSpeed))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .softTintCard(opacity: 0.6, radius: Metrics.softTintCardRadius)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Metrics.adaptiveInk)
                .multilineTextAlignment(.trailing)
        }
    }
}
