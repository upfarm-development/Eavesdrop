import CarPlay
import Foundation
import SwiftData

/// What the car's lists are built from.
@MainActor
enum CarPlayLibrary {
    /// The context the app is already using. Nil before launch work has run, which
    /// is possible: a car can connect before the phone's UI has finished starting,
    /// and an empty list is a better answer than a crash.
    private static var context: ModelContext? {
        PlayerEngine.shared.carPlayContext
    }

    // MARK: Shows

    /// What one show has waiting, counted for the whole library in a single pass.
    struct ShelfCount {
        var downloaded = 0
        var unplayed = 0
    }

    /// Every show, with what it has on its shelf — and only the shows that have something.
    static func showsWithShelf() -> [(podcast: Podcast, shelf: ShelfCount)] {
        guard let context else { return [] }

        let downloaded = DownloadStatus.downloaded.rawValue
        var episodes = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> {
                $0.downloadStatusRaw == downloaded || $0.addedAt != nil || $0.isInQueue
            }
        )
        // No `propertiesToFetch` here, deliberately.

        var counts: [String: ShelfCount] = [:]
        for episode in (try? context.fetch(episodes)) ?? [] {
            let key = LibraryStore.normalize(episode.feedURL)
            var count = counts[key] ?? ShelfCount()
            if episode.downloadStatusRaw == downloaded { count.downloaded += 1 }
            if !episode.isPlayed { count.unplayed += 1 }
            counts[key] = count
        }

        let podcasts = FetchDescriptor<Podcast>(
            sortBy: [SortDescriptor(\.title, comparator: .localizedStandard)]
        )
        let withShelf = ((try? context.fetch(podcasts)) ?? []).compactMap { podcast in
            counts[LibraryStore.normalize(podcast.feedURL)].map { (podcast: podcast, shelf: $0) }
        }

        return ordered(withShelf)
    }

    /// Pinned first, then however the library is sorted on the phone.
    static func ordered(_ shows: [(podcast: Podcast, shelf: ShelfCount)]) -> [(podcast: Podcast, shelf: ShelfCount)] {
        let sort = LibrarySort(rawValue: UserDefaults.standard.string(forKey: "librarySort") ?? "") ?? .title

        return shows.sorted { first, second in
            if first.podcast.isPinned != second.podcast.isPinned { return first.podcast.isPinned }
            if first.podcast.isPinned {
                return first.podcast.pinnedOrder < second.podcast.pinnedOrder
            }

            switch sort {
            case .title:
                return first.podcast.title.localizedStandardCompare(second.podcast.title) == .orderedAscending
            case .recentlyAdded:
                return first.podcast.dateAdded > second.podcast.dateAdded
            case .recentlyUpdated:
                return (first.podcast.latestEpisodeDate ?? .distantPast)
                    > (second.podcast.latestEpisodeDate ?? .distantPast)
            case .unplayed:
                // The shelf count already in hand, not the metrics cache the phone uses: same
                // definition — unplayed among what has been chosen — and it is the number these
                // rows are already showing, so the order and the subtitle cannot disagree.
                return first.shelf.unplayed > second.shelf.unplayed
            }
        }
    }

    /// Every show, empty or not. Playlists resolve against the whole library, so
    /// this is what they are given.
    static func shows() -> [Podcast] {
        guard let context else { return [] }
        let descriptor = FetchDescriptor<Podcast>(
            sortBy: [SortDescriptor(\.title, comparator: .localizedStandard)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// "12 downloaded · 3 unplayed", or nothing when neither is true.
    static func shelfSummary(_ shelf: ShelfCount) -> String? {
        var parts: [String] = []
        // Plain text, no inflection markup.
        if shelf.downloaded > 0 { parts.append("\(shelf.downloaded) downloaded") }
        if shelf.unplayed > 0 { parts.append("\(shelf.unplayed) unplayed") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: One show

    /// Newest first, and what is on the phone before what is not.
    static func episodes(of podcast: Podcast, limit: Int) -> [Episode] {
        guard let context else { return [] }
        let bounds = Episode.identityRange(feedURL: podcast.feedURL)
        let lower = bounds.lower
        let upper = bounds.upper

        // The shelf, and nothing else — the same three conditions as `isOnShelf`, in stored fields
        // because a computed property cannot cross into a predicate.
        let downloaded = DownloadStatus.downloaded.rawValue
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> {
                $0.id >= lower && $0.id < upper
                    && ($0.downloadStatusRaw == downloaded || $0.addedAt != nil || $0.isInQueue)
            },
            sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]
        )
        // Asked for more than will be shown, because the sort that matters —
        // downloaded first — cannot be expressed in the fetch, and taking the limit
        // before applying it would hide a downloaded episode behind newer streams.
        descriptor.fetchLimit = limit * 3
        let fetched = (try? context.fetch(descriptor)) ?? []
        let ordered = fetched.sorted { first, second in
            if first.isDownloaded != second.isDownloaded { return first.isDownloaded }
            return first.publishedAt > second.publishedAt
        }
        return Array(ordered.prefix(limit))
    }

    // MARK: Playlists

    static func playlists() -> [Playlist] {
        guard let context else { return [] }
        let descriptor = FetchDescriptor<Playlist>(sortBy: [SortDescriptor(\Playlist.sortIndex)])
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: Latest

    /// The same fortnight the phone's Latest shows, filtered the same way.
    static func latest(limit: Int) -> [Episode] {
        guard let context else { return [] }
        let defaults = UserDefaults.standard
        let showsEverything = defaults.bool(forKey: "latestShowsEverything")
        let followedOnly = defaults.object(forKey: "latestFollowedOnly") as? Bool ?? true
        let chosen = Set(
            (defaults.string(forKey: "latestChosenFeeds") ?? "")
                .split(separator: "\n")
                .map(String.init)
        )

        var episodes = LatestEpisodes.fetch(in: context)
        if !showsEverything { episodes = episodes.filter(LatestEpisodes.isOutstanding) }

        if !chosen.isEmpty {
            episodes = episodes.filter { chosen.contains($0.feedURL) }
        } else if followedOnly {
            let followed = LatestEpisodes.feedsFollowingNewEpisodes(in: context)
            episodes = episodes.filter { followed.contains($0.feedURL) }
        }
        return Array(episodes.prefix(limit))
    }

    // MARK: Downloaded

    /// One show's downloaded episodes, newest first.
    static func downloads(of podcast: Podcast, limit: Int) -> [Episode] {
        guard let context else { return [] }
        let bounds = Episode.identityRange(feedURL: podcast.feedURL)
        let lower = bounds.lower
        let upper = bounds.upper
        let downloaded = DownloadStatus.downloaded.rawValue

        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> {
                $0.id >= lower && $0.id < upper && $0.downloadStatusRaw == downloaded
            },
            sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: Artwork

    /// The show's cover, for every row — never the episode's own picture.
    static func coverURL(for episode: Episode) -> URL? {
        episode.podcastArtworkURL.flatMap { URL(string: $0) }
    }

    static func coverURL(for podcast: Podcast) -> URL? {
        podcast.artworkURL.flatMap { URL(string: $0) }
    }

    static func coverURL(for playlist: Playlist) -> URL? {
        playlist.coverArtworkURLs.first
    }

    // MARK: Row text

    /// What sits under the title: the show when the list spans several, and always
    /// how much is left rather than how long it is. In a car "31 min left" answers
    /// the question being asked; a duration does not.
    static func rowDetail(for episode: Episode, showingShow: Bool) -> String {
        var parts: [String] = []
        if showingShow { parts.append(episode.podcastTitle) }
        parts.append(episode.hasStarted ? episode.remainingText : episode.durationText)
        if !episode.isDownloaded { parts.append("Streaming") }
        return parts.joined(separator: " · ")
    }
}
