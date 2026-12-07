import Foundation
import Network
import Observation
import SwiftData

/// Applies the auto-download, auto-delete and retention rules. Every decision here
/// reads `ResolvedSettings`, so a podcast override wins over the global default.
@MainActor
@Observable
final class AutomationEngine {
    static let shared = AutomationEngine()

    private(set) var isOnExpensiveNetwork = false
    private(set) var lastSweep: Date?

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var settings: AppSettings?
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let expensive = path.isExpensive || path.usesInterfaceType(.cellular)
            Task { @MainActor in self.isOnExpensiveNetwork = expensive }
        }
        monitor.start(queue: DispatchQueue(label: "network.monitor"))
    }

    func configure(context: ModelContext, settings: AppSettings) {
        self.context = context
        self.settings = settings
    }

    /// Whether this has a context and a settings record to answer with.
    var isConfigured: Bool { context != nil && settings != nil }

    private func resolved(for podcast: Podcast) -> ResolvedSettings {
        guard let settings else { return .fallback }
        return podcast.settings(global: settings)
    }

    /// Whether a download started now would actually move bytes.
    var downloadsAllowedNow: Bool {
        guard isOnExpensiveNetwork else { return true }
        return settings?.allowCellularDownloads ?? false
    }

    // MARK: - Adding by hand

    /// Applies the show's download rule to an episode the reader just added.
    func didAddByHand(_ episode: Episode, in context: ModelContext? = nil) {
        guard let podcast = podcast(for: episode, in: context) else { return }
        guard resolved(for: podcast).autoDownload == .download else { return }
        DownloadManager.shared.download(
            episode,
            allowCellular: settings?.allowCellularDownloads ?? false
        )
    }

    // MARK: - New episodes

    /// Called after a refresh with the episodes that were not previously known.
    func handleNewEpisodes(
        _ rawEpisodes: [Episode],
        for podcast: Podcast,
        alsoDownload: [Episode] = []
    ) {
        // Trailers and promos are about the show rather than episodes of it, and following a show
        // is asking for the episodes.
        let newEpisodes = (settings?.filtersAnnouncements ?? false)
            ? rawEpisodes.filter { !EpisodeNoise.isNoise(title: $0.title) }
            : rawEpisodes

        let extra = (settings?.filtersAnnouncements ?? false)
            ? alsoDownload.filter { !EpisodeNoise.isNoise(title: $0.title) }
            : alsoDownload

        guard !newEpisodes.isEmpty || !extra.isEmpty else { return }
        let rules = resolved(for: podcast)

        // Following no longer queues anything.

        // Announced before the download rules, which can return early: whether a show is worth
        // telling you about has nothing to do with whether the network happens to allow downloading
        // it right now.
#if DEBUG || PERF_LOGGING
        Diagnostics.log("new episodes: \(newEpisodes.count) for \(podcast.title), alerts=\(rules.notifyNewEpisodes)")
#endif

        if rules.notifyNewEpisodes, !newEpisodes.isEmpty {
            NewEpisodeNotifier.announce(newEpisodes, for: podcast)
        }

        let candidates = (newEpisodes + extra).sorted { $0.publishedAt > $1.publishedAt }
        if rules.autoDownload == .download {
            // "Episodes to keep" decides how many, so a keep count of 5 downloads
            // the 5 newest and retention trims anything older. 0 means no limit.
            let limit = rules.episodesToKeep
            let targets = limit > 0 ? Array(candidates.prefix(limit)) : candidates
            for episode in targets {
                episode.autoDownloadAttempted = true
                DownloadManager.shared.download(episode, allowCellular: settings?.allowCellularDownloads ?? false)
            }
        }

        enforceRetention(for: podcast)
        try? context?.save()
    }

    // MARK: - Catching up

    /// Applies the download rule to recent episodes it has not yet been applied to.
    func catchUpAutoDownloads() {
        guard let context, settings != nil else { return }
        let podcasts = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []
        let cutoff = Date.now.addingTimeInterval(-LibraryStore.recentWindow)
        let none = DownloadStatus.none.rawValue

        for podcast in podcasts {
            let rules = resolved(for: podcast)
            guard rules.autoDownload == .download else { continue }

            let bounds = Episode.identityRange(feedURL: podcast.feedURL)
            let lower = bounds.lower
            let upper = bounds.upper
            let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { item in
                item.id >= lower && item.id < upper
                    && item.publishedAt > cutoff
                    && !item.isPlayed
                    && !item.autoDownloadAttempted
                    && item.downloadStatusRaw == none
            })
            guard let found = try? context.fetch(descriptor), !found.isEmpty else { continue }

            // Not an episode somebody added to Yours by hand and then chose not to
            // download, and not one they waved away in Latest.
            let eligible = found
                .filter { $0.addedAt == nil || $0.addedByDownload }
                .filter { $0.dismissedAt == nil }
                .filter { !(settings?.filtersAnnouncements ?? false) || !EpisodeNoise.isNoise(title: $0.title) }
                .sorted { $0.publishedAt > $1.publishedAt }

            let limit = rules.episodesToKeep
            let targets = limit > 0 ? Array(eligible.prefix(limit)) : eligible
            for episode in targets {
                episode.autoDownloadAttempted = true
                DownloadManager.shared.download(
                    episode,
                    allowCellular: settings?.allowCellularDownloads ?? false
                )
            }
            // The rest of what it looked at has been considered too. Leaving them
            // unmarked would offer them again once the newer ones were gone.
            for episode in found where !targets.contains(where: { $0.id == episode.id }) {
                episode.autoDownloadAttempted = true
            }
        }
        try? context.save()
    }

    // MARK: - Finished episodes

    /// The show an episode belongs to. Was a relationship until episodes moved to
    /// a store of their own.
    private func podcast(for episode: Episode, in context: ModelContext?) -> Podcast? {
        podcast(withFeed: episode.feedURL, in: context)
    }

    private func podcast(withFeed feed: String, in context: ModelContext?) -> Podcast? {
        // Falls back to the engine's own context.
        guard let context = context ?? self.context else { return nil }
        var descriptor = FetchDescriptor<Podcast>(predicate: #Predicate { $0.feedURL == feed })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    func episodeDidFinish(_ episode: Episode, context: ModelContext?) {
        guard let podcast = podcast(for: episode, in: context) else { return }
        let rules = resolved(for: podcast)

        if rules.autoDelete == .whenPlayed {
            retire(episode)
        }
        enforceRetention(for: podcast)
        // The same fallback as the lookup, or the work above is done and never
        // written when the caller had no context to give.
        try? (context ?? self.context)?.save()
    }

    // MARK: - Periodic sweep

    /// Runs the time-based auto-delete rules and retention limits across the library.
    func runMaintenance() {
        guard let context else { return }

        catchUpAutoDownloads()

        // Only downloaded episodes can be auto-deleted or trimmed, and they're a
        // tiny slice of the library — fetch just those rather than walking every
        // podcast's full episode list.
        let complete = DownloadStatus.downloaded.rawValue
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.downloadStatusRaw == complete }
        )
        let downloads = (try? context.fetch(descriptor)) ?? []

        // Shows whose downloads never arrived have nothing downloaded to find
        // them by, so they are found by what is left over instead.
        let pending = DownloadStatus.stalledCandidates.map(\.rawValue)
        let leftovers = FetchDescriptor<Episode>(
            predicate: #Predicate { pending.contains($0.downloadStatusRaw) }
        )
        let leftoverFeeds = Set(((try? context.fetch(leftovers)) ?? []).map(\.feedURL))

        // Shows set to Stream have neither, and are found by what the app put on
        // their shelf instead.
        let nothing = DownloadStatus.none.rawValue
        let automatic = FetchDescriptor<Episode>(
            predicate: #Predicate {
                $0.addedByPlay || $0.queuedAutomatically
                    || ($0.addedByDownload && $0.downloadStatusRaw == nothing)
            }
        )
        let automaticFeeds = Set(((try? context.fetch(automatic)) ?? []).map(\.feedURL))

        guard !downloads.isEmpty || !leftoverFeeds.isEmpty || !automaticFeeds.isEmpty else {
            lastSweep = .now
            return
        }

        for feed in leftoverFeeds { trimStalledDownloads(forFeed: feed) }

        let byPodcast = Dictionary(grouping: downloads) { $0.feedURL }
        for (feed, episodes) in byPodcast {
            guard let podcast = podcast(withFeed: feed, in: context) else { continue }
            applyAutoDelete(to: podcast, downloads: episodes)
            enforceRetention(for: podcast, downloads: episodes)
        }
        for feed in automaticFeeds {
            guard let podcast = podcast(withFeed: feed, in: context) else { continue }
            trimAutomatic(for: podcast)
        }

        lastSweep = .now
        try? context.save()
    }

    private func applyAutoDelete(to podcast: Podcast, downloads: [Episode]) {
        let rules = resolved(for: podcast)
        guard let grace = rules.autoDelete.grace else { return }

        let nowPlayingID = PlayerEngine.shared.currentEpisode?.id

        for episode in downloads {
            guard episode.id != nowPlayingID else { continue }

            if rules.autoDelete.countsFromDownload {
                guard let downloadedAt = episode.downloadedAt,
                      Date.now.timeIntervalSince(downloadedAt) >= grace else { continue }
            } else {
                guard episode.isPlayed,
                      let playedAt = episode.playedAt,
                      Date.now.timeIntervalSince(playedAt) >= grace else { continue }
            }

            retire(episode)
        }
    }

    /// Auto-delete is about clearing finished episodes out of the way, so it takes the episode off
    /// the shelf as well as removing any file.
    private func retire(_ episode: Episode) {
        DownloadManager.shared.deleteFile(for: episode)
        episode.setAdded(false)
    }

    /// "How many episodes to keep before deleting old ones" — applied to downloads, newest kept,
    /// oldest removed.
    private func enforceRetention(for podcast: Podcast) {
        guard let context, resolved(for: podcast).episodesToKeep > 0 else { return }
        let feed = podcast.feedURL
        trimStalledDownloads(forFeed: feed)
        let complete = DownloadStatus.downloaded.rawValue
        let prefix = Episode.identity(feedURL: feed, guid: "")
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.id.starts(with: prefix) && $0.downloadStatusRaw == complete }
        )
        guard let downloads = try? context.fetch(descriptor) else { return }
        enforceRetention(for: podcast, downloads: downloads)
        trimAutomatic(for: podcast)
    }

    /// The episodes that "Episodes to keep" may take off the shelf although they are not downloads:
    /// the ones the app put there, not the listener.
    static func automaticOverflow(
        in episodes: [Episode],
        limit: Int,
        nowPlayingID: String?
    ) -> [Episode] {
        guard limit > 0 else { return [] }
        // Files first, then the places held for episodes with none.
        let files = episodes.filter { $0.isDownloaded }
            .sorted { $0.publishedAt > $1.publishedAt }
        let placeholders = episodes.filter { isAutomatic($0) }
            .sorted { $0.publishedAt > $1.publishedAt }
        return (files + placeholders).dropFirst(limit).filter {
            isAutomatic($0) && !$0.hasStarted && $0.id != nowPlayingID
        }
    }

    /// On the shelf only because the app put it there, and not a file.
    static func isAutomatic(_ episode: Episode) -> Bool {
        guard !episode.isDownloaded else { return false }
        return episode.addedByPlay
            || (episode.queuedAutomatically && episode.isInQueue && episode.addedAt == nil)
            || (episode.addedByDownload && episode.downloadStatus == .none)
    }

    private func trimAutomatic(for podcast: Podcast) {
        guard let context else { return }
        let limit = resolved(for: podcast).episodesToKeep
        guard limit > 0 else { return }

        let prefix = Episode.identity(feedURL: podcast.feedURL, guid: "")
        let complete = DownloadStatus.downloaded.rawValue
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate {
                $0.id.starts(with: prefix)
                    && ($0.downloadStatusRaw == complete || $0.addedByPlay || $0.queuedAutomatically
                        || $0.addedByDownload)
            }
        )
        guard let held = try? context.fetch(descriptor) else { return }

        let leaving = Self.automaticOverflow(
            in: held,
            limit: limit,
            nowPlayingID: PlayerEngine.shared.currentEpisode?.id
        )
        if !leaving.isEmpty {
            Diagnostics.log("retention: \(leaving.count) off Yours for \(podcast.title), keep \(limit)")
        }
        for episode in leaving {
            if episode.isInQueue { PlayerEngine.shared.removeFromQueue(episode) }
            // Off the shelf, not out of the feed: it stays in All Episodes with
            // its played state, and adding it again is one tap.
            episode.setAdded(false)
            EpisodeStateSync.record(episode, in: context)
        }

        // The tile's badge counts what is on the shelf, and this just took episodes off it.
        if !leaving.isEmpty {
            // Saved first: a recount reading from another context sees only what
            // has been written.
            try? context.save()
            LibraryMetrics.shared.invalidate(feedURL: podcast.feedURL)
        }
    }

    private func enforceRetention(for podcast: Podcast, downloads: [Episode]) {
        let limit = resolved(for: podcast).episodesToKeep
        guard limit > 0 else { return }

        let nowPlayingID = PlayerEngine.shared.currentEpisode?.id
        let ordered = downloads.sorted { $0.publishedAt > $1.publishedAt }

        guard ordered.count > limit else { return }
        for episode in ordered.dropFirst(limit) where episode.id != nowPlayingID {
            DownloadManager.shared.deleteFile(for: episode)
        }
    }

    /// Clears off the shelf the downloads that were asked for and never arrived, once they are
    /// further back than the show keeps.
    func trimStalledDownloads(forFeed feed: String) {
        guard let context, let podcast = podcast(withFeed: feed, in: context) else { return }
        let limit = resolved(for: podcast).episodesToKeep
        guard limit > 0 else { return }

        let holding = ([DownloadStatus.downloaded] + DownloadStatus.stalledCandidates).map(\.rawValue)
        let prefix = Episode.identity(feedURL: feed, guid: "")
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.id.starts(with: prefix) && holding.contains($0.downloadStatusRaw) }
        )
        guard let candidates = try? context.fetch(descriptor), candidates.count > limit else { return }

        let manager = DownloadManager.shared
        let nowPlayingID = PlayerEngine.shared.currentEpisode?.id
        let ordered = candidates.sorted { $0.publishedAt > $1.publishedAt }

        for episode in ordered.dropFirst(limit) {
            let stalled = episode.downloadStatus != .downloaded
                && !manager.isActive(episode)
                && !manager.isWaiting(episode)
            guard stalled, episode.id != nowPlayingID else { continue }
            manager.deleteFile(for: episode)
        }
    }

    /// Preview text for the settings screens: what the current rules will do.
    func retentionSummary(for podcast: Podcast?) -> String {
        let rules = podcast.map(resolved(for:)) ?? settings?.defaults ?? .fallback
        var parts: [String] = []
        parts.append(rules.autoDownload == .stream ? "Stream new episodes" : "Download new episodes")
        parts.append(rules.autoDelete == .never ? "keep downloads" : "delete \(rules.autoDelete.label.lowercased())")
        if rules.episodesToKeep > 0 { parts.append("keep \(rules.episodesToKeep)") }
        return parts.joined(separator: " · ")
    }
}
