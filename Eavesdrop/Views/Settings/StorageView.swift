import SwiftData
import SwiftUI

/// What the app is keeping on disk, and how to get rid of it.
struct StorageView: View {
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(AutomationEngine.self) private var automation

    @Query(filter: #Predicate<Episode> { $0.downloadStatusRaw == "downloaded" })
    private var downloadedEpisodes: [Episode]

    // Anything mid-transfer or stalled. Not a section of its own any more: this
    // is transient, and a segmented control whose second half is empty except
    // for the ninety seconds a download is running is a control nobody needs.
    @Query(filter: #Predicate<Episode> {
        $0.downloadStatusRaw == "queued"
            || $0.downloadStatusRaw == "downloading"
            || $0.downloadStatusRaw == "failed"
            || $0.downloadStatusRaw == "paused"
    })
    private var transferringEpisodes: [Episode]

    @State private var selectedGroup: ShowStorage?
    @State private var artworkBytes: Int64 = 0
    @State private var freeBytes: Int64 = 0
    @State private var isShowingFullError = false
    @State private var confirmingDeleteAll = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                meter

                if !transferringEpisodes.isEmpty {
                    TransfersPanel()
                }

                if downloadedEpisodes.isEmpty {
                    EmptyStateView(
                        symbol: "internaldrive",
                        title: "Nothing on disk",
                        message: "Episodes you download are kept here. Tap the download button on any episode, or turn on auto download in Settings."
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                } else {
                    reclaim
                    shows
                }

                otherStorage
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 26)
        }
        .background { AmbientBackground(tint: .teal) }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selectedGroup) { StorageShowView(group: $0) }
        .task { await measure() }
        .confirmationDialog(
            "Delete every download?",
            isPresented: $confirmingDeleteAll,
            titleVisibility: .visible
        ) {
            Button("Delete \(downloadedEpisodes.count) Episodes", role: .destructive) {
                for episode in downloadedEpisodes { downloads.deleteFile(for: episode) }
                Task { await measure() }
            }
        } message: {
            Text("Frees \(FileStore.formatted(bytes: totalBytes)). The episodes stay in your library and can be downloaded again.")
        }
    }

    // MARK: - The number, with something to measure it against

    /// A total on its own doesn't answer the question. "4.2 GB" is only alarming
    /// or fine relative to what is left on the phone, which is the comparison
    /// somebody makes in their head anyway — badly, and with the wrong number.
    private var meter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(FileStore.formatted(bytes: totalBytes))
                    .font(.largeTitle.weight(.semibold))
                    .monospacedDigit()
                Text("in \(downloadedEpisodes.count) episodes")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if freeBytes > 0 {
                GeometryReader { geo in
                    let share = min(1, Double(totalBytes) / Double(totalBytes + freeBytes))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule()
                            .fill(Color.appAccent)
                            // Always visible: a library that is a rounding error
                            // next to the free space still deserves to show that
                            // the bar is measuring something.
                            .frame(width: max(6, geo.size.width * share))
                    }
                }
                .frame(height: 8)

                Text("\(FileStore.formatted(bytes: freeBytes)) free on this iPhone")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = downloads.lastError {
                Button {
                    withAnimation(.snappy) { isShowingFullError.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(error)
                            .multilineTextAlignment(.leading)
                            .lineLimit(isShowingFullError ? nil : 2)
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
    }

    // MARK: - The easy win

    /// Deleting what you have already heard is the one sweep nobody regrets, and it cuts across
    /// shows, which is why grouping by podcast alone isn't enough.
    @ViewBuilder
    private var reclaim: some View {
        let played = downloadedEpisodes.filter(\.isPlayed)
        let playedBytes = played.reduce(0) { $0 + $1.fileSize }

        VStack(spacing: 0) {
            if !played.isEmpty {
                Button {
                    for episode in played { downloads.deleteFile(for: episode) }
                    Task { await measure() }
                } label: {
                    row(
                        symbol: "checkmark.circle",
                        title: "Delete Played Episodes",
                        detail: "\(played.count) episode\(played.count == 1 ? "" : "s") · \(FileStore.formatted(bytes: playedBytes))"
                    )
                }
                .buttonStyle(.plain)

                Divider().opacity(0.35)
            }

            Button {
                automation.runMaintenance()
                Task { await measure() }
            } label: {
                // The old button said "Run Cleanup" and nothing else, which gave
                // no way to know whether pressing it would remove one episode or
                // everything. The rules it will apply are the detail line.
                row(
                    symbol: "sparkles",
                    title: "Apply Cleanup Rules",
                    detail: automation.retentionSummary(for: nil)
                )
            }
            .buttonStyle(.plain)

            Divider().opacity(0.35)

            Button(role: .destructive) {
                confirmingDeleteAll = true
            } label: {
                row(
                    symbol: "trash",
                    title: "Delete All Downloads",
                    detail: FileStore.formatted(bytes: totalBytes),
                    tint: .red
                )
            }
            .buttonStyle(.plain)
        }
        .background(.thinMaterial, in: .rect(cornerRadius: 14))
    }

    // MARK: - Where the space actually went

    private var shows: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("By Podcast")
                .font(.headline)

            LazyVStack(spacing: 0) {
                let groups = showGroups
                ForEach(groups) { group in
                    SwipeToRemove(
                        title: "Delete",
                        symbol: "trash",
                        action: {
                            for episode in group.episodes { downloads.deleteFile(for: episode) }
                            Task { await measure() }
                        },
                        onTap: { selectedGroup = group }
                    ) {
                        ShowStorageRow(group: group, largest: groups.first?.bytes ?? 1)
                    }

                    if group.id != groups.last?.id {
                        Divider().opacity(0.35)
                    }
                }
            }
        }
    }

    // MARK: - Everything that isn't audio

    private var otherStorage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Other")
                .font(.headline)

            Button(role: .destructive) {
                Task {
                    await ArtworkCache.shared.clear()
                    await measure()
                }
            } label: {
                row(
                    symbol: "photo.badge.arrow.down",
                    title: "Clear Artwork Cache",
                    detail: FileStore.formatted(bytes: artworkBytes)
                )
            }
            .buttonStyle(.plain)
            .background(.thinMaterial, in: .rect(cornerRadius: 14))

            Text("Covers are fetched again as you browse, so clearing this costs a little loading rather than anything permanent.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Pieces

    private func row(symbol: String, title: String, detail: String, tint: Color? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .frame(width: 24)
                .foregroundStyle(tint ?? Color.appAccent)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(tint ?? .primary)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(.rect)
    }

    // MARK: - Data

    private var totalBytes: Int64 {
        downloadedEpisodes.reduce(0) { $0 + $1.fileSize }
    }

    /// Largest first. The default order was "recently added", inherited from the
    /// shelf, which is a browsing order — it puts the newest download at the top
    /// whether it is nine megabytes or nine hundred.
    private var showGroups: [ShowStorage] {
        Dictionary(grouping: downloadedEpisodes, by: \.feedURL)
            .map { ShowStorage(feedURL: $0.key, episodes: $0.value) }
            .sorted { ($0.bytes, $1.title) > ($1.bytes, $0.title) }
    }

    private func measure() async {
        artworkBytes = await ArtworkCache.shared.diskUsage()
        freeBytes = FileStore.availableBytes()
    }
}

/// One podcast's downloads, and what they weigh.
struct ShowStorage: Hashable, Identifiable {
    var feedURL: String
    var episodes: [Episode]

    var id: String { feedURL }
    var bytes: Int64 { episodes.reduce(0) { $0 + $1.fileSize } }
    var title: String { episodes.first?.podcastTitle ?? "Unknown Podcast" }
    /// The show's cover, not an episode's. A group is the podcast, and episode
    /// art is a banner often enough that it would be the wrong picture as well
    /// as the wrong shape.
    var artworkURL: URL? {
        episodes.first?.podcastArtworkURL.flatMap { URL(string: $0)?.secured }
            ?? episodes.first?.displayArtworkURL
    }
    var playedCount: Int { episodes.count(where: \.isPlayed) }
}

private struct ShowStorageRow: View {
    var group: ShowStorage
    /// The biggest group on the screen, so every bar is read against the same
    /// scale. Against the total instead, a library spread over thirty shows
    /// draws thirty bars all too short to compare.
    var largest: Int64

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: group.artworkURL, cornerRadius: 10, maxPixelSize: ArtworkCache.rowPixels)
                .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 5) {
                Text(group.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text("^[\(group.episodes.count) episode](inflect: true)")
                    if group.playedCount > 0 {
                        Text("· \(group.playedCount) played")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule()
                            .fill(Color.appAccent.opacity(0.85))
                            .frame(width: max(4, geo.size.width * min(1, Double(group.bytes) / Double(max(largest, 1)))))
                    }
                }
                .frame(height: 5)
            }

            Text(FileStore.formatted(bytes: group.bytes))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 9)
        .contentShape(.rect)
    }
}

/// One podcast's downloaded episodes, biggest first.
struct StorageShowView: View {
    var group: ShowStorage

    @Environment(DownloadManager.self) private var downloads
    @Environment(\.dismiss) private var dismiss

    @State private var selectedEpisode: Episode?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(group.episodes.sorted { $0.fileSize > $1.fileSize }) { episode in
                    SwipeToRemove(
                        title: "Delete",
                        symbol: "trash",
                        isEnabled: episode.isDownloaded,
                        action: {
                            downloads.deleteFile(for: episode)
                            // Nothing left to look at, and the group behind this
                            // screen no longer exists either.
                            if group.episodes.allSatisfy({ !$0.isDownloaded }) { dismiss() }
                        },
                        onTap: { selectedEpisode = episode }
                    ) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(episode.title)
                                    .font(.subheadline)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(episode.publishedAt, format: .dateTime.day().month(.abbreviated))
                                    if episode.isPlayed { Text("· Played") }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 0)

                            Text(FileStore.formatted(bytes: episode.fileSize))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10)
                        .contentShape(.rect)
                    }

                    Divider().opacity(0.35)
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 26)
        }
        .background { AmbientBackground(artwork: group.artworkURL) }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selectedEpisode) { EpisodeDetailView(episode: $0) }
    }
}
