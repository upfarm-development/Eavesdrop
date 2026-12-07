import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// Guards the hand-written predicate in `PlaylistCounts` against `isOnShelf`.
@MainActor
struct PlaylistCountTests {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        return try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
    }

    /// One episode per interesting combination of the flags the shelf depends on.
    @discardableResult
    private func seed(_ context: ModelContext, feedURL: String = "https://example.com/feed") -> Podcast {
        let podcast = Podcast(feedURL: feedURL, title: "Show", author: "A", summary: "")
        context.insert(podcast)

        func add(_ guid: String, configure: (Episode) -> Void) {
            let episode = Episode(
                guid: guid,
                feedURL: feedURL,
                title: guid,
                audioURL: "https://example.com/\(guid).mp3",
                publishedAt: .now
            )
            configure(episode)
            context.insert(episode)
        }

        add("plain") { _ in }                                              // off the shelf
        add("downloaded") { $0.downloadStatusRaw = DownloadStatus.downloaded.rawValue }
        add("added") { $0.addedAt = .now }
        add("queued") { $0.isInQueue = true }
        add("added-played") { $0.addedAt = .now; $0.isPlayed = true }
        add("added-started") { $0.addedAt = .now; $0.playbackPosition = 42 }
        add("downloaded-played") {
            $0.downloadStatusRaw = DownloadStatus.downloaded.rawValue
            $0.isPlayed = true
        }
        return podcast
    }

    /// Every combination of the three filters, checked against the Swift routine
    /// the SQL is standing in for.
    @Test("SQL count agrees with the Swift filters", arguments: [
        (false, false, false), (true, false, false), (false, true, false), (false, false, true),
        (true, true, false), (true, false, true), (false, true, true), (true, true, true)
    ])
    func agreesWithSwift(_ flags: (unplayed: Bool, downloaded: Bool, inProgress: Bool)) async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let podcast = seed(context)

        let playlist = Playlist(name: "All")
        playlist.includesAllPodcasts = true
        playlist.onlyUnplayed = flags.unplayed
        playlist.onlyDownloaded = flags.downloaded
        playlist.onlyInProgress = flags.inProgress
        context.insert(playlist)
        try context.save()

        let viaSwift = playlist.episodes(in: [podcast], context: context).count
        let viaSQL = playlist.episodeCount(in: [podcast], context: context)

        #expect(viaSQL == viaSwift, "filters \(flags) disagreed")
    }

    @Test("an episode limit caps the count")
    func honoursLimit() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let podcast = seed(context)

        let playlist = Playlist(name: "Capped")
        playlist.includesAllPodcasts = true
        playlist.episodeLimit = 2
        context.insert(playlist)
        try context.save()

        #expect(playlist.episodeCount(in: [podcast], context: context) == 2)
        #expect(playlist.episodes(in: [podcast], context: context).count == 2)
    }

    /// The hand-picked path counts by matching `Episode.id`'s feed prefix, so a
    /// second show in the library must not leak into the total.
    @Test("a hand-picked playlist counts only its own shows")
    func handPickedIgnoresOtherShows() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let mine = seed(context, feedURL: "https://example.com/mine")
        seed(context, feedURL: "https://example.com/theirs")

        let playlist = Playlist(name: "Just mine")
        playlist.includesAllPodcasts = false
        playlist.podcasts = [mine]
        context.insert(playlist)
        try context.save()

        let expected = playlist.episodes(in: [mine], context: context).count
        #expect(expected > 0)
        #expect(playlist.episodeCount(in: [mine], context: context) == expected)
    }
}

/// How the episode list is gathered, which changed shape for speed.
@MainActor
struct PlaylistResolutionTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    @discardableResult
    private func show(_ context: ModelContext, _ name: String, shelved: Int) -> Podcast {
        let feed = "https://example.com/\(name).xml"
        let podcast = Podcast(feedURL: feed, title: name)
        context.insert(podcast)

        for index in 0..<shelved {
            let episode = Episode(
                guid: "\(name)-\(index)",
                feedURL: feed,
                title: "\(name) \(index)",
                audioURL: "https://example.com/\(name)-\(index).mp3",
                publishedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86_400)
            )
            episode.addedAt = .now
            context.insert(episode)
        }
        // One that is not on the shelf at all, which must never be picked up.
        let ignored = Episode(
            guid: "\(name)-off-shelf",
            feedURL: feed,
            title: "\(name) off shelf",
            audioURL: "https://example.com/\(name)-off.mp3",
            publishedAt: .now
        )
        context.insert(ignored)
        return podcast
    }

    @Test("a hand-picked playlist takes only its own shows' shelf")
    func picksOnlyItsOwnShows() throws {
        let context = try makeContext()
        let mine = show(context, "mine", shelved: 2)
        show(context, "theirs", shelved: 40)
        let library = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []

        let playlist = Playlist(name: "Two")
        playlist.includesAllPodcasts = false
        playlist.podcasts = [mine]
        context.insert(playlist)

        let episodes = playlist.episodes(in: library, context: context)
        #expect(episodes.count == 2)
        #expect(episodes.allSatisfy { $0.feedURL == mine.feedURL })
    }

    @Test("a playlist over everything takes every show's shelf")
    func coversTheWholeLibrary() throws {
        let context = try makeContext()
        show(context, "one", shelved: 3)
        show(context, "two", shelved: 4)
        let library = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []

        let playlist = Playlist(name: "All")
        playlist.includesAllPodcasts = true
        context.insert(playlist)

        #expect(playlist.episodes(in: library, context: context).count == 7)
    }

    @Test("several chosen shows are gathered together, and stay sorted")
    func gathersSeveralShows() throws {
        let context = try makeContext()
        let first = show(context, "first", shelved: 2)
        let second = show(context, "second", shelved: 3)
        show(context, "unwanted", shelved: 5)
        let library = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []

        let playlist = Playlist(name: "Both")
        playlist.includesAllPodcasts = false
        playlist.podcasts = [first, second]
        context.insert(playlist)

        let episodes = playlist.episodes(in: library, context: context)
        #expect(episodes.count == 5)
        // Gathering per show must not leave them grouped by show.
        let dates = episodes.map(\.publishedAt)
        #expect(dates == dates.sorted(by: >), "newest first, across both shows")
    }
}
