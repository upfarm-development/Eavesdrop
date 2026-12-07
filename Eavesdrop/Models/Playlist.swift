import Foundation
import SwiftData

@Model
final class Playlist {
    var name: String = ""
    var symbol: String = "list.star"
    var tintName: String = TintName.pink.rawValue
    var sortIndex: Int = 0
    var dateCreated: Date = Date()

    /// The podcasts feeding this playlist. The inverse lives on `Podcast.playlists`.
    // CloudKit refuses to mirror a store where any relationship is non-optional —
    // to-many included, which is easy to miss. The stored side is therefore
    // optional; callers keep using a plain array through the accessor below.
    var storedPodcasts: [Podcast]?

    var podcasts: [Podcast] {
        get { storedPodcasts ?? [] }
        set { storedPodcasts = newValue }
    }

    /// When true the playlist draws from the whole library and ignores `podcasts`.
    var includesAllPodcasts: Bool = false

    // Filters
    var onlyUnplayed: Bool = true
    var onlyDownloaded: Bool = false
    var onlyInProgress: Bool = false
    /// 0 = no limit.
    var episodeLimit: Int = 0
    var sortRaw: String = EpisodeSort.newestFirst.rawValue

    init(name: String, symbol: String = "list.star", tintName: String = TintName.pink.rawValue, sortIndex: Int = 0) {
        self.name = name
        self.symbol = symbol
        self.tintName = tintName
        self.sortIndex = sortIndex
        self.dateCreated = .now
    }

    var tint: TintName { TintName(rawValue: tintName) ?? .pink }

    var sort: EpisodeSort {
        get { EpisodeSort(rawValue: sortRaw) ?? .newestFirst }
        set { sortRaw = newValue.rawValue }
    }

    /// Resolve the playlist against the library.
    func episodes(in library: [Podcast], context: ModelContext) -> [Episode] {
        let sources = includesAllPodcasts ? library : podcasts
        guard !sources.isEmpty else { return [] }

        // Only what's on the shelf.
        let downloaded = DownloadStatus.downloaded.rawValue

        // Narrowed by show in the database rather than in Swift afterwards.
        var pool: [Episode]
        if includesAllPodcasts {
            let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
                episode.downloadStatusRaw == downloaded || episode.addedAt != nil || episode.isInQueue
            })
            pool = (try? context.fetch(descriptor)) ?? []
        } else {
            pool = sources.flatMap { podcast -> [Episode] in
                let bounds = Episode.identityRange(feedURL: podcast.feedURL)
                let lower = bounds.lower
                let upper = bounds.upper
                let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
                    episode.id >= lower && episode.id < upper
                        && (episode.downloadStatusRaw == downloaded
                            || episode.addedAt != nil
                            || episode.isInQueue)
                })
                return (try? context.fetch(descriptor)) ?? []
            }
        }

        if onlyUnplayed { pool = pool.filter { !$0.isPlayed } }
        if onlyDownloaded { pool = pool.filter(\.isDownloaded) }
        if onlyInProgress { pool = pool.filter(\.hasStarted) }

        let ordered = pool.sorted(by: sort)
        guard episodeLimit > 0 else { return ordered }
        return Array(ordered.prefix(episodeLimit))
    }

    /// How many episodes this resolves to, without building the list.
    @MainActor
    func episodeCount(in library: [Podcast], context: ModelContext) -> Int {
        guard includesAllPodcasts else { return episodes(in: library, context: context).count }

        // Captured as constants so the predicate stays one SQL query whatever
        // the filters are, rather than a query per combination.
        let downloaded = DownloadStatus.downloaded.rawValue
        let unplayedOnly = onlyUnplayed
        let downloadedOnly = onlyDownloaded
        let inProgressOnly = onlyInProgress

        // Mirrors `isOnShelf` and the three filters above, in stored fields —
        // the computed properties they use can't cross into a predicate.
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
            (episode.downloadStatusRaw == downloaded || episode.addedAt != nil || episode.isInQueue)
                && (!unplayedOnly || !episode.isPlayed)
                && (!downloadedOnly || episode.downloadStatusRaw == downloaded)
                && (!inProgressOnly || (episode.playbackPosition > 5 && !episode.isPlayed))
        })

        let total = (try? context.fetchCount(descriptor)) ?? 0
        return episodeLimit > 0 ? min(total, episodeLimit) : total
    }

    var filterSummary: String {
        var parts: [String] = []
        parts.append(includesAllPodcasts ? "All podcasts" : "\(podcasts.count) podcast\(podcasts.count == 1 ? "" : "s")")
        if onlyUnplayed { parts.append("unplayed") }
        if onlyDownloaded { parts.append("downloaded") }
        if onlyInProgress { parts.append("in progress") }
        if episodeLimit > 0 { parts.append("max \(episodeLimit)") }
        return parts.joined(separator: " · ")
    }

    var coverArtworkURLs: [URL] {
        let sources = podcasts.sorted { $0.sortIndex < $1.sortIndex }
        return sources.compactMap(\.artworkImageURL).prefix(4).map { $0 }
    }
}
