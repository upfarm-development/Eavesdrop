import Foundation
import SwiftData
import Testing

@testable import Eavesdrop

/// What the Latest screen shows, and what clears from it.
@MainActor
struct LatestEpisodesTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func episode(_ guid: String, daysAgo: Int) -> Episode {
        Episode(
            guid: guid,
            feedURL: "https://example.com/feed",
            title: guid,
            audioURL: "https://example.com/\(guid).mp3",
            publishedAt: Date.now.addingTimeInterval(-Double(daysAgo) * 24 * 60 * 60)
        )
    }

    /// The rule that matters, and the one asked for by name: queueing an episode
    /// is "yes, later", not "done with". An episode that vanished from here the
    /// moment it was queued would be one you had to remember on your own.
    @Test("queueing an episode does not clear it")
    func queuedStaysOutstanding() {
        let queued = episode("queued", daysAgo: 1)
        queued.isInQueue = true

        #expect(LatestEpisodes.isOutstanding(queued))
    }

    @Test("played and dismissed both clear it")
    func playedAndDismissedClear() {
        let played = episode("played", daysAgo: 1)
        played.isPlayed = true

        let dismissed = episode("dismissed", daysAgo: 1)
        dismissed.dismissedAt = .now

        #expect(LatestEpisodes.isOutstanding(played) == false)
        #expect(LatestEpisodes.isOutstanding(dismissed) == false)
    }

    /// A downloaded or added episode is likewise only intent, not completion.
    @Test("downloading or adding does not clear it")
    func addedStaysOutstanding() {
        let added = episode("added", daysAgo: 2)
        added.addedAt = .now

        #expect(LatestEpisodes.isOutstanding(added))
    }

    @Test("only episodes inside the window are fetched, newest first")
    func windowAndOrder() throws {
        let context = try makeContext()
        for (guid, days) in [("today", 0), ("lastWeek", 7), ("lastMonth", 30), ("longAgo", 400)] {
            context.insert(episode(guid, daysAgo: days))
        }
        try context.save()

        let fetched = LatestEpisodes.fetch(in: context)

        #expect(fetched.map(\.title) == ["today", "lastWeek"], "a fortnight, so the month-old one is out")
    }

    /// A back catalogue arriving at once must not read as news: what decides is
    /// when an episode was published, not when the app first saw it.
    @Test("a freshly imported back catalogue does not appear")
    func backCatalogueStaysOut() throws {
        let context = try makeContext()
        for year in 1...5 {
            context.insert(episode("old-\(year)", daysAgo: 365 * year))
        }
        try context.save()

        #expect(LatestEpisodes.fetch(in: context).isEmpty)
    }

    @Test("episodes group under the day they were published, newest day first")
    func grouping() {
        let groups = LatestEpisodes.groupedByDay([
            episode("yesterday", daysAgo: 1),
            episode("today", daysAgo: 0)
        ])

        #expect(groups.count == 2)
        #expect(groups.first?.episodes.first?.title == "today")
    }
}
