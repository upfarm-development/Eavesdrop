import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// `EpisodeState` and the pass that keeps it in step.
@MainActor
struct EpisodeStateTests {
    private static let feed = "https://example.com/feed"

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        return try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
    }

    @discardableResult
    private func add(_ context: ModelContext, _ guid: String, configure: (Episode) -> Void = { _ in }) -> Episode {
        let episode = Episode(
            guid: guid,
            feedURL: Self.feed,
            title: guid,
            audioURL: "https://example.com/\(guid).mp3",
            publishedAt: .now
        )
        configure(episode)
        context.insert(episode)
        return episode
    }

    private func states(_ container: ModelContainer) -> [EpisodeState] {
        (try? ModelContext(container).fetch(FetchDescriptor<EpisodeState>())) ?? []
    }

    /// The queue's order rides on this record now, and a field that is absorbed but never applied —
    /// or the reverse — is one that silently does not sync.
    @Test("a queue position survives the round trip")
    func queueOrderRoundTrips() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let episode = add(context, "queued") {
            $0.isInQueue = true
            $0.queueOrder = 7
        }
        try context.save()

        let state = EpisodeState(id: episode.id, feedURL: episode.feedURL)
        #expect(state.absorb(episode), "a new position is a change worth exporting")
        #expect(state.queueOrder == 7)

        let elsewhere = add(context, "elsewhere")
        state.apply(to: elsewhere)
        #expect(elsewhere.queueOrder == 7, "the other device has to be told where it sits")
    }

    @Test("the feed is recoverable from an episode's identity")
    func feedURLRoundTrips() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let episode = add(context, "one")
        #expect(episode.feedURL == Self.feed)
    }

    /// A feed URL containing the separator would split in the wrong place. It
    /// cannot appear in a URL, but the assumption is worth pinning down.
    @Test("a query string doesn't confuse the identity")
    func awkwardFeedURL() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let awkward = "https://example.com/feed?a=1&b=2"
        let episode = Episode(guid: "g", feedURL: awkward, title: "t", audioURL: "u", publishedAt: .now)
        context.insert(episode)
        #expect(episode.feedURL == awkward)
    }

    @Test("only touched episodes get a state record")
    func onlyTouchedEpisodes() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        add(context, "untouched")
        add(context, "played") { $0.isPlayed = true }
        add(context, "part-way") { $0.playbackPosition = 42 }
        add(context, "added") { $0.addedAt = .now }
        add(context, "queued") { $0.isInQueue = true }
        add(context, "downloaded") { $0.downloadStatusRaw = DownloadStatus.downloaded.rawValue }
        try context.save()

        let result = await EpisodeStateSync.reconcile(in: container)
        #expect(result.written == 5)
        #expect(!states(container).contains { $0.id.hasSuffix("untouched") })
    }

    @Test("every unreconstructible field is carried")
    func carriesTheState() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let when = Date(timeIntervalSince1970: 1_770_000_000)

        add(context, "one") {
            $0.playbackPosition = 123.5
            $0.isPlayed = true
            $0.playedAt = when
            $0.addedAt = when
            $0.isInQueue = true
            $0.addedByDownload = true
        }
        try context.save()
        _ = await EpisodeStateSync.reconcile(in: container)

        let state = try #require(states(container).first)
        #expect(state.playbackPosition == 123.5)
        #expect(state.isPlayed)
        #expect(state.playedAt == when)
        #expect(state.addedAt == when)
        #expect(state.isInQueue)
        #expect(state.addedByDownload)
        #expect(state.feedURL == Self.feed)
    }

    /// Every write is a CloudKit export, so a pass that changes nothing must
    /// write nothing.
    @Test("reconciling twice writes nothing the second time")
    func idempotent() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        add(context, "one") { $0.isPlayed = true; $0.playbackPosition = 10 }
        try context.save()

        let first = await EpisodeStateSync.reconcile(in: container)
        let second = await EpisodeStateSync.reconcile(in: container)
        #expect(first.written == 1)
        #expect(second.written == 0)
        #expect(second.removed == 0)
    }

    @Test("a changed position updates the existing record rather than adding one")
    func updatesInPlace() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let episode = add(context, "one") { $0.playbackPosition = 10 }
        try context.save()
        _ = await EpisodeStateSync.reconcile(in: container)

        episode.playbackPosition = 99
        try context.save()
        let second = await EpisodeStateSync.reconcile(in: container)

        #expect(second.written == 1)
        #expect(states(container).count == 1)
        #expect(states(container).first?.playbackPosition == 99)
    }

    @Test("state is dropped when an episode is untouched again")
    func removesStaleState() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let episode = add(context, "one") { $0.addedAt = .now }
        try context.save()
        _ = await EpisodeStateSync.reconcile(in: container)
        #expect(states(container).count == 1)

        episode.setAdded(false)
        try context.save()
        let second = await EpisodeStateSync.reconcile(in: container)
        #expect(second.removed == 1)
        #expect(states(container).isEmpty)
    }

    /// The restore path: state written back onto an episode rebuilt from a feed.
    @Test("state applies back onto a fresh episode")
    func appliesBack() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let original = add(context, "one") {
            $0.playbackPosition = 77
            $0.isPlayed = true
            $0.addedAt = Date(timeIntervalSince1970: 1_770_000_000)
        }
        try context.save()
        _ = await EpisodeStateSync.reconcile(in: container)

        // As if the feed had been fetched again into an empty store.
        let rebuilt = Episode(guid: "one", feedURL: Self.feed, title: "one", audioURL: "u", publishedAt: .now)
        let state = try #require(states(container).first { $0.id == original.id })
        state.apply(to: rebuilt)

        #expect(rebuilt.playbackPosition == 77)
        #expect(rebuilt.isPlayed)
        #expect(rebuilt.addedAt == original.addedAt)
    }
}

/// The restore, end to end: state survives the episode cache being thrown away and rebuilt from
/// feeds.
@MainActor
struct EpisodeCacheRebuildTests {
    private static let feed = "https://example.com/feed"

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        return try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
    }

    @Test("listening survives the episode cache being rebuilt")
    func stateSurvivesRebuild() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let episode = Episode(
            guid: "one",
            feedURL: Self.feed,
            title: "One",
            audioURL: "https://example.com/1.mp3",
            publishedAt: Date(timeIntervalSince1970: 1_770_000_000)
        )
        episode.playbackPosition = 321
        episode.addedAt = Date(timeIntervalSince1970: 1_770_000_500)
        episode.lastPlayedAt = Date(timeIntervalSince1970: 1_770_000_900)
        context.insert(episode)
        try context.save()

        _ = await EpisodeStateSync.reconcile(in: container)

        // The cache is local and disposable — this is what a reinstall does to it.
        context.delete(episode)
        try context.save()
        #expect((try? context.fetchCount(FetchDescriptor<Episode>())) == 0)

        // The feed supplies the episode again, bare.
        let rebuilt = Episode(
            guid: "one",
            feedURL: Self.feed,
            title: "One",
            audioURL: "https://example.com/1.mp3",
            publishedAt: Date(timeIntervalSince1970: 1_770_000_000)
        )
        let states = (try? context.fetch(FetchDescriptor<EpisodeState>())) ?? []
        let state = try #require(states.first { $0.id == rebuilt.id })
        state.apply(to: rebuilt)

        #expect(rebuilt.playbackPosition == 321)
        #expect(rebuilt.addedAt == Date(timeIntervalSince1970: 1_770_000_500))
        #expect(rebuilt.lastPlayedAt == Date(timeIntervalSince1970: 1_770_000_900))
        #expect(rebuilt.isOnShelf, "an added episode must come back on the shelf")
    }

    /// State is keyed by feed and guid, so it has to find its episode again even
    /// though the object it was taken from is long gone.
    @Test("state is matched by identity, not by object")
    func matchedByIdentity() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let episode = Episode(guid: "abc", feedURL: Self.feed, title: "A", audioURL: "u", publishedAt: .now)
        episode.isPlayed = true
        context.insert(episode)
        try context.save()
        _ = await EpisodeStateSync.reconcile(in: container)

        let states = (try? context.fetch(FetchDescriptor<EpisodeState>())) ?? []
        #expect(states.first?.id == Episode.identity(feedURL: Self.feed, guid: "abc"))
        #expect(states.first?.feedURL == Self.feed)
    }
}

/// What counts as a "new episode" for the automation rules.
@MainActor
struct NewEpisodeDetectionTests {
    private static let feed = "https://example.com/feed"

    private func makeStore() throws -> (LibraryStore, ModelContext) {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let settings = AppSettings()
        context.insert(settings)
        let store = LibraryStore()
        store.configure(context: context, settings: settings)
        return (store, context)
    }

    private func parsed(_ guid: String, _ published: Date) -> ParsedEpisode {
        ParsedEpisode(
            guid: guid,
            title: guid,
            summary: "",
            audioURL: "https://example.com/\(guid).mp3",
            artworkURL: nil,
            publishedAt: published,
            duration: 100,
            seasonNumber: nil,
            chaptersURL: nil,
            episodeNumber: nil,
            isExplicit: false,
            byteLength: 0
        )
    }

    /// What the merge's own lookup has to get right, and the one thing no other test here
    /// exercises: finding the episodes a show already has.
    @Test("merging the same feed twice does not duplicate it")
    func secondMergeFindsWhatTheFirstInserted() async throws {
        let (store, context) = try makeStore()
        let podcast = Podcast(feedURL: Self.feed, title: "Show")
        context.insert(podcast)
        try context.save()

        let items = (0..<20).map { index in
            parsed("ep\(index)", Date(timeIntervalSince1970: 1_770_000_000 - Double(index) * 86_400))
        }

        await store.mergeForTesting(items, into: podcast)
        let afterFirst = (try context.fetch(FetchDescriptor<Episode>())).count
        #expect(afterFirst == 20, "the first merge inserts the feed")

        await store.mergeForTesting(items, into: podcast)
        let afterSecond = (try context.fetch(FetchDescriptor<Episode>())).count
        #expect(afterSecond == 20, "the second merge recognises all twenty as known")
    }

    /// The reported bug: a cache rebuild inserts an entire archive, and none of it
    /// is new to the listener.
    @Test("rebuilding the cache queues nothing")
    func rebuiltArchiveIsNotNew() async throws {
        let (store, context) = try makeStore()
        let podcast = Podcast(feedURL: Self.feed, title: "Show")
        // Follow-new-episodes is what turns a miscount into a shelf full of
        // episodes, so the test has it on.
        podcast.overrideFollowNewEpisodes = true
        // The show has been merged before, up to this date.
        let lastSeen = Date(timeIntervalSince1970: 1_770_000_000)
        podcast.lastSeenEpisodeDate = lastSeen
        context.insert(podcast)
        try context.save()

        // A rebuilt cache: every episode is an insert, all of them older.
        let archive = (0..<20).map { index in
            parsed("old\(index)", lastSeen.addingTimeInterval(-Double(index + 1) * 86_400))
        }
        await store.mergeForTesting(archive, into: podcast)

        let queued = (try? context.fetch(FetchDescriptor<Episode>()))?.filter(\.isInQueue) ?? []
        #expect(queued.isEmpty, "a rebuilt archive is not twenty new episodes")
    }

    /// The rule this replaced said the opposite: a genuinely new episode of a followed show landed
    /// in Up Next.
    @Test("following a show does not queue its new episodes")
    func followingDoesNotQueue() async throws {
        let (store, context) = try makeStore()
        let podcast = Podcast(feedURL: Self.feed, title: "Show")
        podcast.overrideFollowNewEpisodes = true
        let lastSeen = Date(timeIntervalSince1970: 1_770_000_000)
        podcast.lastSeenEpisodeDate = lastSeen
        context.insert(podcast)
        try context.save()

        await store.mergeForTesting([
            parsed("old", lastSeen.addingTimeInterval(-86_400)),
            parsed("new", lastSeen.addingTimeInterval(86_400))
        ], into: podcast)

        let episodes = (try? context.fetch(FetchDescriptor<Episode>())) ?? []
        #expect(episodes.contains { $0.guid == "new" }, "the new episode is still merged in")
        #expect(episodes.allSatisfy { !$0.isInQueue }, "nothing reaches the queue on its own")
    }
}
