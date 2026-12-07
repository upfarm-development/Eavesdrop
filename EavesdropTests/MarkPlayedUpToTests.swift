import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// "Mark this and older as played."
@MainActor
struct MarkPlayedUpToTests {
    private static let feed = "https://example.com/feed"
    private static let other = "https://example.com/other"

    private func makeStore() throws -> (LibraryStore, ModelContext, ModelContainer) {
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
        return (store, context, container)
    }

    /// Five episodes, one a day apart, oldest first.
    @discardableResult
    private func seed(_ context: ModelContext, feedURL: String = feed) -> [Episode] {
        let start = Date(timeIntervalSince1970: 1_770_000_000)
        let episodes = (0..<5).map { index -> Episode in
            let episode = Episode(
                guid: "ep\(index)",
                feedURL: feedURL,
                title: "Episode \(index)",
                audioURL: "https://example.com/\(index).mp3",
                publishedAt: start.addingTimeInterval(Double(index) * 86_400)
            )
            context.insert(episode)
            return episode
        }
        return episodes
    }

    @Test("marks the chosen episode and everything published before it")
    func marksOlderOnly() async throws {
        let (store, context, _) = try makeStore()
        let episodes = seed(context)
        try context.save()

        // Index 3 of 0...4 — so 0, 1, 2 and 3 go, and 4 stays.
        let changed = await store.markPlayedUpTo(episodes[3])

        #expect(changed == 4)
        #expect(episodes[0].isPlayed)
        #expect(episodes[1].isPlayed)
        #expect(episodes[2].isPlayed)
        #expect(episodes[3].isPlayed)
        #expect(!episodes[4].isPlayed, "the newer episode must be left alone")
    }

    /// The case that motivated the feature: sorted newest-first, choosing the
    /// second row should leave exactly the newest unplayed.
    @Test("choosing the second newest leaves only the newest unplayed")
    func secondNewest() async throws {
        let (store, context, _) = try makeStore()
        let episodes = seed(context)
        try context.save()

        let newestFirst = episodes.sorted { $0.publishedAt > $1.publishedAt }
        await store.markPlayedUpTo(newestFirst[1])

        let restAllPlayed = newestFirst.dropFirst().allSatisfy(\.isPlayed)
        #expect(!newestFirst[0].isPlayed)
        #expect(restAllPlayed)
    }

    @Test("another show is untouched")
    func staysWithinTheShow() async throws {
        let (store, context, _) = try makeStore()
        let mine = seed(context)
        let theirs = seed(context, feedURL: Self.other)
        try context.save()

        await store.markPlayedUpTo(mine[4])

        let allMinePlayed = mine.allSatisfy(\.isPlayed)
        let noneOfTheirsPlayed = theirs.allSatisfy { !$0.isPlayed }
        #expect(allMinePlayed)
        #expect(noneOfTheirsPlayed)
    }

    @Test("episodes already played aren't counted again")
    func skipsAlreadyPlayed() async throws {
        let (store, context, _) = try makeStore()
        let episodes = seed(context)
        episodes[0].markPlayed(true)
        episodes[1].markPlayed(true)
        try context.save()

        let changed = await store.markPlayedUpTo(episodes[3])
        #expect(changed == 2, "only the two that weren't already played")
    }

    @Test("nothing to do reports nothing done")
    func noOp() async throws {
        let (store, context, _) = try makeStore()
        let episodes = seed(context)
        for episode in episodes { episode.markPlayed(true) }
        try context.save()

        let changed = await store.markPlayedUpTo(episodes[4])
        #expect(changed == 0)
    }

    /// Marking played is listening state, so it has to reach the record that
    /// syncs it — otherwise catching up on one device leaves the others behind.
    @Test("each newly played episode gets a state record")
    func recordsState() async throws {
        let (store, context, container) = try makeStore()
        let episodes = seed(context)
        try context.save()

        await store.markPlayedUpTo(episodes[2])

        let states = (try? ModelContext(container).fetch(FetchDescriptor<EpisodeState>())) ?? []
        let allPlayed = states.allSatisfy(\.isPlayed)
        #expect(states.count == 3)
        #expect(allPlayed)
    }

    /// A published-at tie must not leave one of the pair behind.
    @Test("episodes sharing a publish date are all included")
    func handlesTies() async throws {
        let (store, context, _) = try makeStore()
        let when = Date(timeIntervalSince1970: 1_770_000_000)
        let episodes = (0..<3).map { index -> Episode in
            let episode = Episode(
                guid: "tie\(index)",
                feedURL: Self.feed,
                title: "Tie \(index)",
                audioURL: "u",
                publishedAt: when
            )
            context.insert(episode)
            return episode
        }
        try context.save()

        let changed = await store.markPlayedUpTo(episodes[1])
        #expect(changed == 3)
    }
}

/// Clearing a show's Downloaded & Added shelf.
@MainActor
struct ClearShelfTests {
    private static let feed = "https://example.com/feed"

    private func makeStore() throws -> (LibraryStore, ModelContext, Podcast) {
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

        let podcast = Podcast(feedURL: Self.feed, title: "Show")
        context.insert(podcast)
        return (store, context, podcast)
    }

    @discardableResult
    private func add(_ context: ModelContext, _ guid: String, configure: (Episode) -> Void) -> Episode {
        let episode = Episode(guid: guid, feedURL: Self.feed, title: guid, audioURL: "u", publishedAt: .now)
        configure(episode)
        context.insert(episode)
        return episode
    }

    @Test("added and queued episodes come off, downloads stay")
    func clearsChosenNotDownloaded() async throws {
        let (store, context, podcast) = try makeStore()
        let added = add(context, "added") { $0.addedAt = .now }
        let queued = add(context, "queued") { $0.isInQueue = true; $0.addedAt = .now }
        let downloaded = add(context, "downloaded") {
            $0.downloadStatusRaw = DownloadStatus.downloaded.rawValue
            $0.localFileName = "file.mp3"
        }
        try context.save()

        let cleared = await store.clearShelf(of: podcast)

        #expect(cleared == 2)
        #expect(!added.isAdded)
        #expect(!queued.isInQueue)
        #expect(downloaded.isDownloaded, "the file must survive")
        #expect(downloaded.localFileName == "file.mp3")
    }

    @Test("another show is untouched")
    func staysWithinTheShow() async throws {
        let (store, context, podcast) = try makeStore()
        add(context, "mine") { $0.addedAt = .now }
        let other = Episode(guid: "theirs", feedURL: "https://example.com/other", title: "t", audioURL: "u", publishedAt: .now)
        other.addedAt = .now
        context.insert(other)
        try context.save()

        await store.clearShelf(of: podcast)
        #expect(other.isAdded)
    }

    @Test("state records go with the shelf entries")
    func dropsState() async throws {
        let (store, context, podcast) = try makeStore()
        add(context, "added") { $0.addedAt = .now }
        try context.save()

        let container = context.container
        _ = await EpisodeStateSync.reconcile(in: container)
        #expect(((try? context.fetch(FetchDescriptor<EpisodeState>())) ?? []).count == 1)

        await store.clearShelf(of: podcast)
        let remaining = (try? context.fetch(FetchDescriptor<EpisodeState>())) ?? []
        #expect(remaining.isEmpty, "nothing left to sync back to another device")
    }
}

/// Marking an episode played from the interface, which is a different path from
/// an episode finishing on its own — and one that silently did nothing.
@MainActor
struct MarkPlayedAutomationTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    /// `LibraryStore.setPlayed` passes no context, and the engine used to give up
    /// when it got none — so auto-delete never ran for anything marked played by
    /// hand, however the setting was configured.
    @Test("marking played clears the shelf when the setting asks for it")
    func markingPlayedRunsAutoDelete() throws {
        let context = try makeContext()

        let settings = AppSettings()
        settings.autoDeleteRaw = AutoDeletePolicy.whenPlayed.rawValue
        context.insert(settings)

        let podcast = Podcast(feedURL: "https://example.com/feed", title: "Show")
        context.insert(podcast)

        let episode = Episode(
            guid: "ep1",
            feedURL: "https://example.com/feed",
            title: "An episode",
            audioURL: "u",
            publishedAt: .now
        )
        episode.addedAt = .now
        context.insert(episode)
        try context.save()

        AutomationEngine.shared.configure(context: context, settings: settings)
        episode.markPlayed(true)
        AutomationEngine.shared.episodeDidFinish(episode, context: nil)

        #expect(episode.addedAt == nil, "taken off the shelf")
        #expect(episode.isInQueue == false)
    }
}
