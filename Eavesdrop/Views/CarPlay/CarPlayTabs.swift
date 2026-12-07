import CarPlay
import SwiftData
import UIKit

/// What the four tabs hold, and what happens when a row is tapped.
@MainActor
enum CarPlayTabs {
    /// Every list is capped by the system, and the cap is a runtime property rather
    /// than a number anybody should write down — it has changed between releases.
    /// Asked once here so the same answer is used everywhere.
    private static var itemCap: Int { CPListTemplate.maximumItemCount }

    static func root(open: @escaping (CPTemplate) -> Void) -> CPTabBarTemplate {
        let tabs: [CPTemplate] = [
            home(open: open),
            playlists(open: open),
            latest(open: open),
            downloaded(open: open)
        ]
        // Trimmed to the cap rather than trusted to fit. Four is inside every
        // version's limit today, but a tab silently dropped by the system is a
        // worse way to find out than a list that was cut on purpose.
        return CPTabBarTemplate(templates: Array(tabs.prefix(CPTabBarTemplate.maximumTabCount)))
    }

    /// Fills rows in once their covers are ready.
    private static func fillCovers(_ rows: [(item: CPListItem, url: URL)]) {
        guard !rows.isEmpty else { return }
        // The cap is in points; the cache wants pixels, and car screens are retina.
        let side = max(CPListItem.maximumImageSize.width, CPListItem.maximumImageSize.height)
        let pixels = side * 3

        Task { @MainActor in
            for row in rows {
                guard let image = await ArtworkCache.shared.image(for: row.url, maxPixelSize: pixels) else { continue }
                row.item.setImage(image)
            }
        }
    }

    /// Pairs episode rows with the cover to load for each.
    private static func covers(for episodes: [Episode], items: [CPListItem]) -> [(item: CPListItem, url: URL)] {
        zip(episodes, items).compactMap { episode, item in
            CarPlayLibrary.coverURL(for: episode).map { (item, $0) }
        }
    }

    // MARK: Home — the only tab you drill into

    /// Shows, alphabetically, each pushing its episodes.
    private static func home(open: @escaping (CPTemplate) -> Void) -> CPListTemplate {
        let shows = CarPlayLibrary.showsWithShelf()
        var covers: [(item: CPListItem, url: URL)] = []
        // One short of the cap: the note below is a row like any other, and going
        // over means the system drops one — which would be either a show you can
        // play or the line explaining why the others are missing.
        var items: [CPListItem] = shows.prefix(max(itemCap - 1, 0)).map { show in
            let item = CPListItem(
                text: show.podcast.title,
                detailText: CarPlayLibrary.shelfSummary(show.shelf),
                image: nil,
                accessoryImage: nil,
                accessoryType: .disclosureIndicator
            )
            item.handler = { _, completion in
                open(episodes(of: show.podcast, open: open))
                completion()
            }
            if let url = CarPlayLibrary.coverURL(for: show.podcast) { covers.append((item, url)) }
            return item
        }
        fillCovers(covers)

        // A last row saying why a show is missing.
        let note = CPListItem(
            text: "Add episodes on your iPhone to see a show here.",
            detailText: "Only shows with something added or downloaded appear in the car."
        )
        items.append(note)

        let template = CPListTemplate(title: "Home", sections: [CPListSection(items: items)])
        template.tabTitle = "Home"
        template.tabImage = UIImage(systemName: "square.stack")
        template.emptyViewSubtitleVariants = ["Add or download episodes on your iPhone and the shows will appear here."]
        return template
    }

    /// One show's episodes, newest first, downloaded ones first within that.
    private static func episodes(of podcast: Podcast, open: @escaping (CPTemplate) -> Void) -> CPListTemplate {
        let episodes = CarPlayLibrary.episodes(of: podcast, limit: itemCap)
        let items = episodes.enumerated().map { index, episode in
            playable(episode, showingShow: false,
                     following: tail(after: index, of: episodes, limit: queueDepthFromShow),
                     open: open)
        }
        fillCovers(covers(for: episodes, items: items))
        let template = CPListTemplate(title: podcast.title, sections: [CPListSection(items: items)])
        template.emptyViewSubtitleVariants = ["Nothing on this show yet."]
        return template
    }

    // MARK: Playlists — one level, because a playlist is already a list

    private static func playlists(open: @escaping (CPTemplate) -> Void) -> CPListTemplate {
        let playlists = CarPlayLibrary.playlists()
        var covers: [(item: CPListItem, url: URL)] = []
        let items: [CPListItem] = playlists.prefix(itemCap).map { playlist in
            let item = CPListItem(
                text: playlist.name,
                detailText: playlist.filterSummary,
                image: nil,
                accessoryImage: nil,
                accessoryType: .disclosureIndicator
            )
            item.handler = { _, completion in
                open(contents(of: playlist, open: open))
                completion()
            }
            if let url = CarPlayLibrary.coverURL(for: playlist) { covers.append((item, url)) }
            return item
        }
        fillCovers(covers)

        let template = CPListTemplate(title: "Playlists", sections: [CPListSection(items: items)])
        template.tabTitle = "Playlists"
        template.tabImage = UIImage(systemName: "list.star")
        template.emptyViewSubtitleVariants = ["Build a playlist on your iPhone and it will appear here."]
        return template
    }

    /// A playlist's episodes, filled in once they have been worked out.
    private static func contents(of playlist: Playlist, open: @escaping (CPTemplate) -> Void) -> CPListTemplate {
        let template = CPListTemplate(title: playlist.name, sections: [])
        template.emptyViewTitleVariants = ["Loading"]
        template.emptyViewSubtitleVariants = ["Working out what this playlist holds."]

        let limit = itemCap
        Task { @MainActor in
            guard let context = PlayerEngine.shared.carPlayContext else { return }
            let spec = PlaylistContentSpec(playlist, library: CarPlayLibrary.shows())
            let identifiers = await PlaylistContents.resolve(spec, in: context.container)
            let episodes = Array(context.episodes(identifiedBy: identifiers).prefix(limit))

            let items = episodes.enumerated().map { index, episode in
                playable(episode, showingShow: true,
                         following: tail(after: index, of: episodes, limit: limit),
                         open: open)
            }
            fillCovers(covers(for: episodes, items: items))
            template.updateSections([CPListSection(items: items)])
            template.emptyViewSubtitleVariants = ["Nothing matches this playlist right now."]
        }
        return template
    }

    // MARK: Latest — flat, one tap

    private static func latest(open: @escaping (CPTemplate) -> Void) -> CPListTemplate {
        let episodes = CarPlayLibrary.latest(limit: itemCap)
        let items = episodes.enumerated().map { index, episode in
            playable(episode, showingShow: true,
                     following: tail(after: index, of: episodes, limit: queueDepthFromShow),
                     open: open)
        }
        fillCovers(covers(for: episodes, items: items))
        let template = CPListTemplate(title: "Latest", sections: [CPListSection(items: items)])
        template.tabTitle = "Latest"
        template.tabImage = UIImage(systemName: "sparkles")
        template.emptyViewSubtitleVariants = ["Nothing new in the last fortnight."]
        return template
    }

    // MARK: Downloaded — shows first, like Home

    /// The shows with something on the phone, each opening its downloads.
    private static func downloaded(open: @escaping (CPTemplate) -> Void) -> CPListTemplate {
        let shows = CarPlayLibrary.showsWithShelf().filter { $0.shelf.downloaded > 0 }
        var covers: [(item: CPListItem, url: URL)] = []
        let items: [CPListItem] = shows.prefix(itemCap).map { show in
            let item = CPListItem(
                text: show.podcast.title,
                detailText: "\(show.shelf.downloaded) downloaded",
                image: nil,
                accessoryImage: nil,
                accessoryType: .disclosureIndicator
            )
            item.handler = { _, completion in
                open(downloads(of: show.podcast, open: open))
                completion()
            }
            if let url = CarPlayLibrary.coverURL(for: show.podcast) { covers.append((item, url)) }
            return item
        }
        fillCovers(covers)

        let template = CPListTemplate(title: "Downloaded", sections: [CPListSection(items: items)])
        template.tabTitle = "Downloaded"
        template.tabImage = UIImage(systemName: "arrow.down.circle")
        template.emptyViewSubtitleVariants = ["Download an episode on your iPhone to hear it here without a signal."]
        return template
    }

    /// One show's downloads. No show name on the rows — the title above says it.
    private static func downloads(of podcast: Podcast, open: @escaping (CPTemplate) -> Void) -> CPListTemplate {
        let episodes = CarPlayLibrary.downloads(of: podcast, limit: itemCap)
        let items = episodes.enumerated().map { index, episode in
            playable(episode, showingShow: false,
                     following: tail(after: index, of: episodes, limit: queueDepthFromShow),
                     open: open)
        }
        fillCovers(covers(for: episodes, items: items))
        let template = CPListTemplate(title: podcast.title, sections: [CPListSection(items: items)])
        template.emptyViewSubtitleVariants = ["Nothing downloaded from this show."]
        return template
    }

    // MARK: One row that plays

    /// How many episodes follow into the queue from one show's list.
    private static let queueDepthFromShow = 5

    /// What follows an episode in the list it was tapped from.
    static func tail(after index: Int, of episodes: [Episode], limit: Int) -> [Episode] {
        let next = index + 1
        guard next < episodes.count else { return [] }
        return Array(episodes[next...].prefix(limit))
    }

    /// A row that starts the episode and shows the player.
    private static func playable(
        _ episode: Episode,
        showingShow: Bool,
        following: [Episode] = [],
        open: @escaping (CPTemplate) -> Void
    ) -> CPListItem {
        let item = CPListItem(
            text: episode.title,
            detailText: CarPlayLibrary.rowDetail(for: episode, showingShow: showingShow)
        )
        // The car draws its own progress and playing marks, which is worth more
        // than a duration in text: it says where you were without being read.
        item.isPlaying = PlayerEngine.shared.isPlaying(episode)
        item.playbackProgress = episode.progressFraction
        item.playingIndicatorLocation = .leading

        item.handler = { _, completion in
            PlayerEngine.shared.play(episode)
            // Whatever followed it in the list it was tapped from.
            if !following.isEmpty { PlayerEngine.shared.setUpNext(following) }

            // Then show the player, which was the missing half.
            let player = CPNowPlayingTemplate.shared
            player.isUpNextButtonEnabled = !PlayerEngine.shared.upNext.isEmpty
            player.upNextTitle = "Up Next"
            open(player)
            completion()
        }
        return item
    }
}
