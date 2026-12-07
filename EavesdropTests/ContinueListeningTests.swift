import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// The Continue Listening row.
@MainActor
struct ContinueListeningTests {
    private static let feed = "https://example.com/feed"
    private static let day: TimeInterval = 86_400
    private static let start = Date(timeIntervalSince1970: 1_770_000_000)

    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    /// Ten episodes a day apart, oldest first.
    @discardableResult
    private func seed(_ context: ModelContext, feedURL: String = feed, count: Int = 10) -> (Podcast, [Episode]) {
        let podcast = Podcast(feedURL: feedURL, title: "Show")
        context.insert(podcast)
        let episodes = (0..<count).map { index -> Episode in
            let episode = Episode(
                guid: "ep\(index)",
                feedURL: feedURL,
                title: "Episode \(index)",
                audioURL: "u",
                publishedAt: Self.start.addingTimeInterval(Double(index) * Self.day)
            )
            context.insert(episode)
            return episode
        }
        return (podcast, episodes)
    }

    @Test("an episode part-way through is what you get back")
    func resumesInProgress() throws {
        let context = try makeContext()
        let (podcast, episodes) = seed(context)
        podcast.lastPlayedAt = .now
        podcast.lastPlayedPublishedAt = episodes[3].publishedAt
        episodes[3].playbackPosition = 120
        episodes[3].lastPlayedAt = .now
        try context.save()

        let entry = try #require(ContinueListening.entry(for: podcast, in: context))
        #expect(entry.episode.guid == "ep3")
        #expect(entry.kind == .resume)
    }

    /// The case that decided the rule: mid-archive, the next one is what's wanted,
    /// not the newest.
    @Test("finishing one offers the next in sequence, not the latest")
    func offersNextNotNewest() throws {
        let context = try makeContext()
        let (podcast, episodes) = seed(context)
        // Worked through the first four; episode 3 was the last one played.
        for index in 0...3 { episodes[index].markPlayed(true) }
        podcast.lastPlayedAt = .now
        podcast.lastPlayedPublishedAt = episodes[3].publishedAt
        try context.save()

        let entry = try #require(ContinueListening.entry(for: podcast, in: context))
        #expect(entry.episode.guid == "ep4", "the next in line, not ep9")
        #expect(entry.kind == .newEpisode)
    }

    @Test("a show you are caught up on offers nothing")
    func caughtUpOffersNothing() throws {
        let context = try makeContext()
        let (podcast, episodes) = seed(context)
        for episode in episodes { episode.markPlayed(true) }
        podcast.lastPlayedAt = .now
        podcast.lastPlayedPublishedAt = episodes.last?.publishedAt
        try context.save()

        #expect(ContinueListening.entry(for: podcast, in: context) == nil)
    }

    /// And the moment something newer arrives, that same show is back — which is
    /// the "new episode" prompt, from the same rule rather than a second one.
    @Test("a newly published episode brings a caught-up show back")
    func newEpisodeReturns() throws {
        let context = try makeContext()
        let (podcast, episodes) = seed(context)
        for episode in episodes { episode.markPlayed(true) }
        podcast.lastPlayedAt = .now
        podcast.lastPlayedPublishedAt = episodes.last?.publishedAt

        let fresh = Episode(
            guid: "brand-new",
            feedURL: Self.feed,
            title: "Brand new",
            audioURL: "u",
            publishedAt: Self.start.addingTimeInterval(99 * Self.day)
        )
        context.insert(fresh)
        try context.save()

        let entry = try #require(ContinueListening.entry(for: podcast, in: context))
        #expect(entry.episode.guid == "brand-new")
        #expect(entry.kind == .newEpisode)
    }

    @Test("a show never played contributes nothing")
    func neverPlayedIsAbsent() throws {
        let context = try makeContext()
        let (podcast, _) = seed(context)
        try context.save()
        #expect(ContinueListening.entry(for: podcast, in: context) == nil)
    }

    /// What "Remove from Continue Listening" does. Clearing `lastPlayedAt` is the
    /// whole mechanism, so this pins that it removes the show and leaves the
    /// anchor — where the listener had got to — intact.
    @Test("a dismissed show leaves the row but keeps its place")
    func dismissedShowLeavesTheRow() throws {
        let context = try makeContext()
        let (podcast, episodes) = seed(context)
        for index in 0...3 { episodes[index].markPlayed(true) }
        podcast.lastPlayedAt = .now
        podcast.lastPlayedPublishedAt = episodes[3].publishedAt
        try context.save()

        #expect(ContinueListening.entry(for: podcast, in: context) != nil, "offers ep4 first")

        // The dismissal, as `LibraryStore.dismissFromContinueListening` performs it.
        podcast.lastPlayedAt = nil
        try context.save()

        #expect(ContinueListening.entries(in: context).isEmpty)
        #expect(podcast.lastPlayedPublishedAt == episodes[3].publishedAt, "still knows where you were")

        // And playing it again brings the show back at the same place, rather than
        // at the top of the archive.
        podcast.lastPlayedAt = .now
        try context.save()
        #expect(ContinueListening.entry(for: podcast, in: context)?.episode.guid == "ep4")
    }

    /// Taking the offered episode off the shelf is a dismissal, because the rule
    /// itself cannot tell "removed" from "never added" — both leave `addedAt` nil.
    @Test("removing the offered episode from the shelf clears the show")
    func removingOfferedEpisodeDismisses() throws {
        let context = try makeContext()
        let (podcast, episodes) = seed(context)
        episodes[3].playbackPosition = 120
        episodes[3].lastPlayedAt = .now
        episodes[3].addedAt = .now
        podcast.lastPlayedAt = .now
        podcast.lastPlayedPublishedAt = episodes[3].publishedAt
        try context.save()

        let offered = try #require(ContinueListening.entry(for: podcast, in: context))
        #expect(offered.episode.guid == "ep3")

        // What `LibraryStore.setAdded(_:false)` does when the episode taken off the
        // shelf is the one being offered.
        episodes[3].setAdded(false)
        podcast.lastPlayedAt = nil
        try context.save()

        #expect(ContinueListening.entries(in: context).isEmpty)
    }

    @Test("a show untouched for over a month drops out of the row")
    func staleShowsDropOut() throws {
        let context = try makeContext()
        let (recent, recentEpisodes) = seed(context, feedURL: "https://example.com/recent")
        recent.lastPlayedAt = .now
        recent.lastPlayedPublishedAt = recentEpisodes[0].publishedAt

        let (old, oldEpisodes) = seed(context, feedURL: "https://example.com/old")
        old.lastPlayedAt = Date.now.addingTimeInterval(-45 * Self.day)
        old.lastPlayedPublishedAt = oldEpisodes[0].publishedAt
        try context.save()

        let entries = ContinueListening.entries(in: context)
        #expect(entries.count == 1)
        #expect(entries.first?.podcast.feedURL == "https://example.com/recent")
    }

    @Test("shows are ordered by when they were last listened to")
    func orderedByRecency() throws {
        let context = try makeContext()
        for (index, name) in ["a", "b", "c"].enumerated() {
            let (podcast, episodes) = seed(context, feedURL: "https://example.com/\(name)")
            // "a" longest ago, "c" most recent.
            podcast.lastPlayedAt = Date.now.addingTimeInterval(-Double(3 - index) * 3600)
            podcast.lastPlayedPublishedAt = episodes[0].publishedAt
        }
        try context.save()

        let feeds = ContinueListening.entries(in: context).map(\.podcast.feedURL)
        #expect(feeds == [
            "https://example.com/c",
            "https://example.com/b",
            "https://example.com/a"
        ])
    }

    @Test("one entry per show, however many episodes are part-played")
    func oneEntryPerShow() throws {
        let context = try makeContext()
        let (podcast, episodes) = seed(context)
        for index in [2, 5, 7] { episodes[index].playbackPosition = 60 }
        podcast.lastPlayedAt = .now
        podcast.lastPlayedPublishedAt = episodes[7].publishedAt
        try context.save()

        #expect(ContinueListening.entries(in: context).count == 1)
    }

    @Test("the row is capped")
    func respectsLimit() throws {
        let context = try makeContext()
        for index in 0..<20 {
            let (podcast, episodes) = seed(context, feedURL: "https://example.com/\(index)", count: 2)
            podcast.lastPlayedAt = Date.now.addingTimeInterval(-Double(index) * 60)
            podcast.lastPlayedPublishedAt = episodes[0].publishedAt
        }
        try context.save()

        #expect(ContinueListening.entries(in: context, limit: 12).count == 12)
    }
}

extension ContinueListeningEntry.Kind: Equatable {}
