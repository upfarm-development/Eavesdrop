import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// The unplayed tally.
struct LibraryMetricsTests {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        return try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
    }

    @Test("two podcasts sharing a feed URL do not bring the tally down")
    @MainActor
    func duplicateFeedsDoNotTrap() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        // The duplicate. CloudKit has no unique constraints, so this is a state the
        // library can genuinely be in until the dedupe sweep runs.
        let feed = "https://example.com/feed"
        context.insert(Podcast(feedURL: feed, title: "A show"))
        context.insert(Podcast(feedURL: feed, title: "The same show, twice"))
        context.insert(Podcast(feedURL: "https://example.com/other", title: "Another"))
        try context.save()

        let tally = await LibraryMetrics.tallyUnplayed(in: container)

        #expect(tally.count == 2, "one entry per distinct feed, not one per row")
        #expect(tally[feed] == 0)
    }

    @Test("unplayed episodes on the shelf are counted against their feed")
    @MainActor
    func countsShelfEpisodes() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let feed = "https://example.com/feed"
        context.insert(Podcast(feedURL: feed, title: "A show"))
        for index in 0..<3 {
            let episode = Episode(
                guid: "ep\(index)",
                feedURL: feed,
                title: "Episode \(index)",
                audioURL: "u",
                publishedAt: .now
            )
            // On the shelf and unplayed is what the badge counts.
            episode.addedAt = .now
            context.insert(episode)
        }
        try context.save()

        let tally = await LibraryMetrics.tallyUnplayed(in: container)
        #expect(tally[feed] == 3)
    }
}
