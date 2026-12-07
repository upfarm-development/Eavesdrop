import Foundation
import SwiftData

/// What the shows you follow have published lately.
enum LatestEpisodes {
    /// How far back the screen looks.
    static let window: TimeInterval = 14 * 24 * 60 * 60

    /// Bounded so a library that has just imported a decade of back catalogue
    /// cannot fetch it all. Nothing published in a month approaches this.
    static let limit = 400

    /// Everything published inside the window, newest first.
    static func fetch(in context: ModelContext, since: Date = .now) -> [Episode] {
        let cutoff = since.addingTimeInterval(-window)
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.publishedAt > cutoff },
            sortBy: [SortDescriptor(\.publishedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    /// What the unplayed filter leaves behind.
    static func isOutstanding(_ episode: Episode) -> Bool {
        !episode.isPlayed && episode.dismissedAt == nil
    }

    /// The shows set to follow new episodes, as feed URLs.
    @MainActor
    static func feedsFollowingNewEpisodes(in context: ModelContext) -> Set<String> {
        guard let podcasts = try? context.fetch(FetchDescriptor<Podcast>()) else { return [] }
        let global = AppSettings.current(in: context)
        return Set(
            podcasts
                .filter { $0.settings(global: global).followNewEpisodes }
                .map(\.feedURL)
        )
    }

    /// Groups a run of episodes under the day they were published.
    static func groupedByDay(_ episodes: [Episode]) -> [(day: Date, episodes: [Episode])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: episodes) {
            calendar.startOfDay(for: $0.publishedAt)
        }
        return groups
            .map { (day: $0.key, episodes: $0.value.sorted { $0.publishedAt > $1.publishedAt }) }
            .sorted { $0.day > $1.day }
    }
}
