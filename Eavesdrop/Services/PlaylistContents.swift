import Foundation
import SwiftData

/// One playlist's rules, flattened into plain values so they can cross to another
/// actor. The playlist itself can't: SwiftData models belong to the context that
/// fetched them.
struct PlaylistContentSpec: Sendable {
    var includesAllPodcasts: Bool
    var onlyUnplayed: Bool
    var onlyDownloaded: Bool
    var onlyInProgress: Bool
    var episodeLimit: Int
    var sortRaw: String
    /// The feeds this playlist draws on. For an all-podcasts playlist these are
    /// the whole library's, and are used only to answer whether there is anything
    /// to draw from — the query itself asks the database for every shelf episode.
    var feedURLs: [String]

    /// Read the playlist where its models live, so it can be resolved where they
    /// don't. Every caller needs exactly this, and getting one field wrong here
    /// would show up as a playlist quietly holding the wrong episodes.
    init(_ playlist: Playlist, library: [Podcast]) {
        let sources = playlist.includesAllPodcasts ? library : playlist.podcasts
        self.includesAllPodcasts = playlist.includesAllPodcasts
        self.onlyUnplayed = playlist.onlyUnplayed
        self.onlyDownloaded = playlist.onlyDownloaded
        self.onlyInProgress = playlist.onlyInProgress
        self.episodeLimit = playlist.episodeLimit
        self.sortRaw = playlist.sortRaw
        self.feedURLs = sources.map(\.feedURL)
    }
}

extension ModelContext {
    /// Turns resolved identifiers back into episodes on this context, in the order they were given.
    func episodes(identifiedBy identifiers: [String]) -> [Episode] {
        guard !identifiers.isEmpty else { return [] }

        var found: [String: Episode] = [:]
        var start = identifiers.startIndex
        while start < identifiers.endIndex {
            let end = identifiers.index(start, offsetBy: 400, limitedBy: identifiers.endIndex)
                ?? identifiers.endIndex
            let batch = Array(identifiers[start..<end])
            let descriptor = FetchDescriptor<Episode>(
                predicate: #Predicate<Episode> { batch.contains($0.id) }
            )
            for episode in (try? fetch(descriptor)) ?? [] {
                found[episode.id] = episode
            }
            start = end
        }

        return identifiers.compactMap { found[$0] }
    }
}

/// Works out what a playlist holds, off the main actor.
enum PlaylistContents {
    /// The fields the filters and the sort need, and nothing else. Everything a
    /// row draws is faulted later, on the main context, and only for rows that
    /// survive the limit.
    private static let sortingFields: [PartialKeyPath<Episode>] = [
        \.id, \.publishedAt, \.title, \.duration
    ]

    /// `@concurrent` is load-bearing here for the same reason it is in `PlaylistCounts`: under
    /// approachable concurrency a plain `nonisolated async` function just runs on the caller's
    /// actor, which is the main one — which would leave this exactly…
    @concurrent
    static func resolve(
        _ spec: PlaylistContentSpec,
        in container: ModelContainer
    ) async -> [String] {
        guard !spec.feedURLs.isEmpty else { return [] }

        let context = ModelContext(container)

        // Captured as constants so the predicate stays one query whatever the
        // filters are, rather than a query per combination.
        let downloaded = DownloadStatus.downloaded.rawValue
        let unplayedOnly = spec.onlyUnplayed
        let downloadedOnly = spec.onlyDownloaded
        let inProgressOnly = spec.onlyInProgress

        // Mirrors `isOnShelf` and the three filters above, in stored fields — the computed
        // properties they are written as can't cross into a predicate.
        let pool: [Episode]
        if spec.includesAllPodcasts {
            var descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
                (episode.downloadStatusRaw == downloaded || episode.addedAt != nil || episode.isInQueue)
                    && (!unplayedOnly || !episode.isPlayed)
                    && (!downloadedOnly || episode.downloadStatusRaw == downloaded)
                    && (!inProgressOnly || (episode.playbackPosition > 5 && !episode.isPlayed))
            })
            descriptor.propertiesToFetch = sortingFields
            pool = (try? context.fetch(descriptor)) ?? []
        } else {
            // Narrowed by show in the database rather than in Swift afterwards.
            // Episode identifiers begin with the feed they belong to and are
            // indexed, so a range per source is a seek rather than a scan.
            pool = spec.feedURLs.flatMap { feedURL -> [Episode] in
                let bounds = Episode.identityRange(feedURL: feedURL)
                let lower = bounds.lower
                let upper = bounds.upper
                var descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
                    episode.id >= lower && episode.id < upper
                        && (episode.downloadStatusRaw == downloaded
                            || episode.addedAt != nil
                            || episode.isInQueue)
                        && (!unplayedOnly || !episode.isPlayed)
                        && (!downloadedOnly || episode.downloadStatusRaw == downloaded)
                        && (!inProgressOnly || (episode.playbackPosition > 5 && !episode.isPlayed))
                })
                descriptor.propertiesToFetch = sortingFields
                return (try? context.fetch(descriptor)) ?? []
            }
        }

        let ordered = pool.sorted(by: EpisodeSort(rawValue: spec.sortRaw) ?? .newestFirst)
        guard spec.episodeLimit > 0 else { return ordered.map(\.id) }
        return ordered.prefix(spec.episodeLimit).map(\.id)
    }
}
