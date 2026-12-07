import Foundation
import SwiftData

/// One playlist's rules, flattened into plain values so they can cross to another
/// actor. The playlist itself can't: SwiftData models belong to the context that
/// fetched them.
struct PlaylistCountSpec: Sendable {
    var id: PersistentIdentifier
    var includesAllPodcasts: Bool
    var onlyUnplayed: Bool
    var onlyDownloaded: Bool
    var onlyInProgress: Bool
    var episodeLimit: Int
    /// `Episode.id` begins with its feed's URL, which is how a hand-picked
    /// playlist's shows are matched without a feed column on the episode itself.
    var feedPrefixes: [String]
}

/// Counts what a playlist resolves to, off the main actor.
enum PlaylistCounts {
    /// `@concurrent` is load-bearing here for the same reason it is in
    /// `LibraryMetrics`: under approachable concurrency a plain `nonisolated
    /// async` function just runs on the caller's actor, which is the main one.
    @concurrent
    static func tally(
        _ specs: [PlaylistCountSpec],
        in container: ModelContainer
    ) async -> [PersistentIdentifier: Int] {
        guard !specs.isEmpty else { return [:] }

        let context = ModelContext(container)
        var counts: [PersistentIdentifier: Int] = [:]

        for spec in specs {
            let downloaded = DownloadStatus.downloaded.rawValue
            let unplayedOnly = spec.onlyUnplayed
            let downloadedOnly = spec.onlyDownloaded
            let inProgressOnly = spec.onlyInProgress

            // Mirrors `isOnShelf` and the three filters, in stored fields, since the computed
            // properties they're written as can't cross into a predicate.
            let predicate = #Predicate<Episode> { episode in
                (episode.downloadStatusRaw == downloaded || episode.addedAt != nil || episode.isInQueue)
                    && (!unplayedOnly || !episode.isPlayed)
                    && (!downloadedOnly || episode.downloadStatusRaw == downloaded)
                    && (!inProgressOnly || (episode.playbackPosition > 5 && !episode.isPlayed))
            }

            let total: Int
            if spec.includesAllPodcasts {
                total = (try? context.fetchCount(FetchDescriptor<Episode>(predicate: predicate))) ?? 0
            } else {
                // The shelf condition runs first and leaves very little, so matching the chosen
                // feeds in Swift afterwards is cheap — far cheaper than faulting every episode of
                // every chosen show, which is what asking the relationship would do.
                var descriptor = FetchDescriptor<Episode>(predicate: predicate)
                descriptor.propertiesToFetch = [\.id]
                let shelf = (try? context.fetch(descriptor)) ?? []
                let prefixes = spec.feedPrefixes
                total = shelf.reduce(into: 0) { running, episode in
                    if prefixes.contains(where: { episode.id.hasPrefix($0) }) { running += 1 }
                }
            }

            counts[spec.id] = spec.episodeLimit > 0 ? min(total, spec.episodeLimit) : total
        }

        return counts
    }
}
