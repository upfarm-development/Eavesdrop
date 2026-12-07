import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// Guards `PlaylistContents` against the Swift routine it took over from.
@MainActor
struct PlaylistContentsTests {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        return try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
    }

    /// A show whose shelf covers every combination of the flags that matter, plus
    /// one episode off the shelf entirely that must never be picked up.
    @discardableResult
    private func show(_ context: ModelContext, _ name: String) -> Podcast {
        let feed = "https://example.com/\(name).xml"
        let podcast = Podcast(feedURL: feed, title: name)
        context.insert(podcast)

        var index = 0
        func add(_ guid: String, configure: (Episode) -> Void) {
            let episode = Episode(
                guid: "\(name)-\(guid)",
                feedURL: feed,
                title: "\(name) \(guid)",
                audioURL: "https://example.com/\(name)-\(guid).mp3",
                // Distinct and interleaved between shows, so a sort that quietly
                // grouped by show would show up.
                publishedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 3_600)
            )
            episode.duration = Double(600 + index * 30)
            configure(episode)
            context.insert(episode)
            index += 1
        }

        add("off-shelf") { _ in }
        add("downloaded") { $0.downloadStatusRaw = DownloadStatus.downloaded.rawValue }
        add("added") { $0.addedAt = .now }
        add("queued") { $0.isInQueue = true }
        add("added-played") { $0.addedAt = .now; $0.isPlayed = true }
        add("added-started") { $0.addedAt = .now; $0.playbackPosition = 42 }
        add("downloaded-started") {
            $0.downloadStatusRaw = DownloadStatus.downloaded.rawValue
            $0.playbackPosition = 90
        }
        add("downloaded-played") {
            $0.downloadStatusRaw = DownloadStatus.downloaded.rawValue
            $0.isPlayed = true
        }
        return podcast
    }

    /// Built the way both screens build it, so a field read wrongly there is read
    /// wrongly here too and the comparison still catches it.
    private func spec(for playlist: Playlist, library: [Podcast]) -> PlaylistContentSpec {
        PlaylistContentSpec(playlist, library: library)
    }

    /// Every combination of the three filters, over the whole library and over a
    /// hand-picked selection, checked against the routine the SQL stands in for.
    @Test("resolved identifiers match the Swift routine", arguments: [
        (false, false, false), (true, false, false), (false, true, false), (false, false, true),
        (true, true, false), (true, false, true), (false, true, true), (true, true, true)
    ], [true, false])
    func agreesWithSwift(
        _ flags: (unplayed: Bool, downloaded: Bool, inProgress: Bool),
        everything: Bool
    ) async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        let mine = show(context, "mine")
        show(context, "theirs")
        let library = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []

        let playlist = Playlist(name: "Under test")
        playlist.includesAllPodcasts = everything
        if !everything { playlist.podcasts = [mine] }
        playlist.onlyUnplayed = flags.unplayed
        playlist.onlyDownloaded = flags.downloaded
        playlist.onlyInProgress = flags.inProgress
        context.insert(playlist)
        // The resolver reads through a context of its own, which sees only what
        // has been written down.
        try context.save()

        let viaSwift = playlist.episodes(in: library, context: context).map(\.id)
        let viaSQL = await PlaylistContents.resolve(spec(for: playlist, library: library), in: container)

        #expect(viaSQL == viaSwift, "filters \(flags), everything \(everything)")
    }

    /// Order is part of the answer: the page lists them as they arrive.
    @Test("every sort order survives the move", arguments: EpisodeSort.allCases)
    func keepsTheSortOrder(_ sort: EpisodeSort) async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        show(context, "one")
        show(context, "two")
        let library = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []

        let playlist = Playlist(name: "Sorted")
        playlist.includesAllPodcasts = true
        playlist.sort = sort
        context.insert(playlist)
        try context.save()

        let viaSwift = playlist.episodes(in: library, context: context).map(\.id)
        let viaSQL = await PlaylistContents.resolve(spec(for: playlist, library: library), in: container)

        #expect(viaSQL == viaSwift, "\(sort.label) disagreed")
    }

    @Test("an episode limit takes the first few of the sorted list, not of the pool")
    func honoursLimit() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        show(context, "one")
        show(context, "two")
        let library = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []

        let playlist = Playlist(name: "Capped")
        playlist.includesAllPodcasts = true
        playlist.episodeLimit = 3
        context.insert(playlist)
        try context.save()

        let viaSwift = playlist.episodes(in: library, context: context).map(\.id)
        let viaSQL = await PlaylistContents.resolve(spec(for: playlist, library: library), in: container)

        #expect(viaSQL.count == 3)
        #expect(viaSQL == viaSwift)
    }

    /// A hand-picked playlist with nothing picked resolves to nothing, rather than
    /// falling through to the whole library.
    @Test("a playlist with no sources resolves to nothing")
    func noSourcesResolvesEmpty() async throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        show(context, "one")
        let library = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []

        let playlist = Playlist(name: "Empty")
        playlist.includesAllPodcasts = false
        context.insert(playlist)
        try context.save()

        let viaSwift = playlist.episodes(in: library, context: context).map(\.id)
        let viaSQL = await PlaylistContents.resolve(spec(for: playlist, library: library), in: container)

        #expect(viaSwift.isEmpty)
        #expect(viaSQL.isEmpty)
    }
}
