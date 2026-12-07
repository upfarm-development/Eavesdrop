import Foundation
import SwiftData

/// One card in the Continue Listening row.
struct ContinueListeningEntry: Identifiable {
    enum Kind {
        /// Part-way through: resume where you stopped.
        case resume
        /// Caught up on this show and it has published since.
        case newEpisode
    }

    var id: String { episode.id }
    let podcast: Podcast
    let episode: Episode
    let kind: Kind
}

/// Builds the Continue Listening row.
enum ContinueListening {
    /// How many shows the row will carry.
    static let limit = 6

    /// A show untouched for this long drops out, or the row silently becomes a
    /// graveyard of things somebody gave up on.
    static let staleAfter: TimeInterval = 30 * 24 * 60 * 60

    @MainActor
    static func entries(in context: ModelContext, limit: Int = ContinueListening.limit) -> [ContinueListeningEntry] {
        let cutoff = Date.now.addingTimeInterval(-staleAfter)
        // Captured, not referenced inside the predicate: `Date.distantPast` there
        // is a type member the macro cannot turn into a value.
        let floor = Date.distantPast
        // `??` rather than `flatMap`: a closure inside a predicate cannot be translated to SQL, so
        // the first version of this loaded all ninety-seven podcasts and filtered them in memory —
        // 39ms to produce two cards, measured, for what should be an…
        var descriptor = FetchDescriptor<Podcast>(
            predicate: #Predicate { podcast in
                (podcast.lastPlayedAt ?? floor) > cutoff
            },
            sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit

        let recent = (try? context.fetch(descriptor)) ?? []
        return recent.compactMap { entry(for: $0, in: context) }
    }

    /// What one show contributes, or nothing.
    @MainActor
    static func entry(for podcast: Podcast, in context: ModelContext) -> ContinueListeningEntry? {
        let prefix = Episode.identity(feedURL: podcast.feedURL, guid: "")

        // Part-way through beats anything unstarted: resuming is what somebody
        // came back for.
        var inProgress = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> { episode in
                episode.id.starts(with: prefix)
                    && !episode.isPlayed
                    && episode.playbackPosition > 5
            },
            sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)]
        )
        inProgress.fetchLimit = 1
        if let episode = (try? context.fetch(inProgress))?.first {
            return ContinueListeningEntry(podcast: podcast, episode: episode, kind: .resume)
        }

        // Otherwise the next one along. Without an anchor there is no "along" to
        // speak of, so the show contributes nothing rather than its whole archive.
        guard let anchor = podcast.lastPlayedPublishedAt else { return nil }

        var next = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> { episode in
                episode.id.starts(with: prefix)
                    && !episode.isPlayed
                    && episode.publishedAt > anchor
            },
            sortBy: [SortDescriptor(\.publishedAt, order: .forward)]
        )
        next.fetchLimit = 1
        guard let episode = (try? context.fetch(next))?.first else { return nil }

        return ContinueListeningEntry(podcast: podcast, episode: episode, kind: .newEpisode)
    }
}
