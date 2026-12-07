import Foundation
import Observation
import SwiftData
import UIKit

/// Owns subscribing, refreshing and organising — everything that mutates the library.
@MainActor
@Observable
final class LibraryStore {
    private(set) var refreshingFeeds: Set<String> = []
    private(set) var isRefreshingAll = false
    /// Shows finished and shows to do in the sweep running now, so a restore can
    /// say how far along it is rather than only that it is busy.
    private(set) var refreshCompleted = 0
    private(set) var refreshTotal = 0
    /// Whether the sweep in progress is one anybody asked for.
    private(set) var refreshIsAnnounced = false
    /// Whether a sweep has actually refreshed anything this launch.
    private(set) var hasCompletedSweep = false
    private(set) var lastRefreshedAll: Date?
    var errorMessage: String?

    /// A podcast just added by hand, waiting to be set up. RootView presents the
    /// sheet so it works the same whichever screen the subscribe came from — and so
    /// it isn't torn down when that screen dismisses itself.
    var pendingSetupPodcast: Podcast?

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var settings: AppSettings?

    /// Nesting depth of `beginBatch()`. Above zero, routine saves are deferred.
    @ObservationIgnored private var batchDepth = 0
    @ObservationIgnored private var settingsSavePending = false

    @ObservationIgnored private var refreshAllTask: Task<Void, Never>?

    func configure(context: ModelContext, settings: AppSettings) {
        self.context = context
        self.settings = settings
    }

    func isRefreshing(_ podcast: Podcast) -> Bool {
        refreshingFeeds.contains(podcast.feedURL)
    }

    // MARK: - Subscribing

    @discardableResult
    func subscribe(feedURL: String) async throws -> Podcast {
        guard let context else { throw FeedError.badURL }
        let normalized = Self.normalize(feedURL)

        if let existing = podcast(withFeed: normalized) {
            return existing
        }

        let parsed = try await FeedService.load(feedURL: normalized)
        let podcast = Podcast(
            feedURL: normalized,
            title: parsed.title,
            author: parsed.author,
            summary: parsed.summary
        )
        podcast.artworkURL = parsed.artworkURL
        podcast.websiteURL = parsed.websiteURL
        podcast.language = parsed.language
        podcast.categories = parsed.categories
        podcast.isSerial = parsed.isSerial
        podcast.sortIndex = nextSortIndex()
        context.insert(podcast)
        invalidateFeedIndex()

        await merge(parsed.episodes, into: podcast, isInitialImport: true)
        podcast.lastRefreshed = .now
        FeedCache.markChecked(podcast.feedURL)
        podcast.lastSeenEpisodeDate = Self.latestPublished(in: parsed.episodes.map(\.publishedAt))
        persist()
        return podcast
    }

    @discardableResult
    func subscribe(to directory: DirectoryPodcast) async throws -> Podcast {
        let podcast = try await subscribe(feedURL: directory.feedURL)
        // The directory usually has better artwork than the feed itself.
        if let artwork = directory.artworkURL {
            podcast.artworkURL = artwork
        }
        if podcast.author.isEmpty { podcast.author = directory.author }
        if podcast.categories.isEmpty { podcast.categories = directory.genres }
        persist()
        return podcast
    }

    /// Offers the setup sheet for a freshly added podcast, unless the prompt is switched off — in
    /// which case it simply follows the global defaults.
    func cancelSetup(for podcast: Podcast) {
        pendingSetupPodcast = nil
        Task { @MainActor [weak self] in self?.unsubscribe(podcast) }
    }

    func requestSetup(for podcast: Podcast) {
        guard settings?.promptOnSubscribe ?? true else { return }
        pendingSetupPodcast = podcast
    }

    func isSubscribed(feedURL: String) -> Bool {
        podcast(withFeed: Self.normalize(feedURL)) != nil
    }

    /// The show an episode belongs to. Was a relationship; the two now live in
    /// different stores, so it is a lookup by feed URL.
    func podcast(for episode: Episode) -> Podcast? {
        podcast(withFeed: episode.feedURL)
    }

    /// Every episode of a show, by identity prefix rather than by relationship.
    func episodes(of podcast: Podcast) -> [Episode] {
        guard let context else { return [] }
        // The half-open range, not `starts(with:)`. A prefix match is not
        // something SQLite can answer from an index, so this was reading every
        // episode in the library — twenty thousand rows to find three hundred.
        let bounds = Episode.identityRange(feedURL: podcast.feedURL)
        let lower = bounds.lower
        let upper = bounds.upper
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.id >= lower && $0.id < upper }
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func bookmarks(for episode: Episode) -> [Bookmark] {
        guard let context else { return [] }
        let id = episode.id
        let descriptor = FetchDescriptor<Bookmark>(
            predicate: #Predicate { $0.episodeID == id },
            sortBy: [SortDescriptor(\.position)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Shows by feed URL, so a row can name its show without asking the store.
    @ObservationIgnored private var feedIndex: [String: Podcast]?
    @ObservationIgnored private var feedIndexBuilt: CFAbsoluteTime = 0

    /// Drops the index after anything that adds or removes a show.
    func invalidateFeedIndex() {
        feedIndex = nil
    }

    private func rebuildFeedIndex(_ context: ModelContext) {
#if DEBUG || PERF_LOGGING
        LookupCost.fetched()
#endif
        let all = (try? context.fetch(FetchDescriptor<Podcast>())) ?? []
        feedIndex = Dictionary(all.map { ($0.feedURL, $0) }, uniquingKeysWith: { first, _ in first })
        feedIndexBuilt = CFAbsoluteTimeGetCurrent()
    }

    func podcast(withFeed feedURL: String) -> Podcast? {
        guard let context else { return nil }
        if feedIndex == nil { rebuildFeedIndex(context) }

        if let hit = feedIndex?[feedURL] {
            guard hit.isDeleted else { return hit }
            // A show removed without going through `unsubscribe` — iCloud
            // collapsing a duplicate, say. Answer from a fresh index rather than
            // handing back a tombstone.
            rebuildFeedIndex(context)
            return feedIndex?[feedURL].flatMap { $0.isDeleted ? nil : $0 }
        }

        // A miss can mean a show arrived from iCloud since the index was built.
        // Rebuilding on every miss would put the old per-row fetch straight back
        // for episodes whose show really has gone, so at most once a second.
        guard CFAbsoluteTimeGetCurrent() - feedIndexBuilt > 1 else { return nil }
        rebuildFeedIndex(context)
        return feedIndex?[feedURL]
    }

    func unsubscribe(_ podcast: Podcast) {
#if DEBUG || PERF_LOGGING
        let began = CFAbsoluteTimeGetCurrent()
        defer {
            Diagnostics.log(String(
                format: "unsubscribe %@ took %.0fms",
                podcast.title,
                (CFAbsoluteTimeGetCurrent() - began) * 1000
            ))
        }
#endif
        guard let context else { return }
        let feed = podcast.feedURL
        if PlayerEngine.shared.currentEpisode?.feedURL == feed {
            PlayerEngine.shared.stop()
        }

        // Once, not once an episode.
        PlayerEngine.shared.removeFromQueue(feedURL: feed)

        // The cascade delete went with the relationship, so the episodes have to
        // be removed explicitly now.
        let bounds = Episode.identityRange(feedURL: feed)
        let lower = bounds.lower
        let upper = bounds.upper

        // Files first, and only from the episodes that have one.
        let downloaded = DownloadStatus.downloaded.rawValue
        var withFiles = FetchDescriptor<Episode>(
            predicate: #Predicate<Episode> {
                $0.id >= lower && $0.id < upper && $0.downloadStatusRaw == downloaded
            }
        )
        withFiles.propertiesToFetch = [\.localFileName]
        for episode in (try? context.fetch(withFiles)) ?? [] {
            if let name = episode.localFileName { FileStore.remove(fileNamed: name) }
        }

        // Then the rows, without building an object for each one on the way to
        // deleting it. Fifteen hundred episodes were being materialised, held and
        // thrown away — all of it on the main actor, with the tap waiting.
        try? context.delete(
            model: Episode.self,
            where: #Predicate<Episode> { $0.id >= lower && $0.id < upper }
        )

        // Bookmarks stay a row at a time. They live in the synced store, and a
        // batch delete goes around the CloudKit mirroring rather than through it,
        // which leaves the other device still holding them. There are never many.
        let bookmarks = FetchDescriptor<Bookmark>(
            predicate: #Predicate<Bookmark> { $0.episodeID >= lower && $0.episodeID < upper }
        )
        for bookmark in (try? context.fetch(bookmarks)) ?? [] {
            context.delete(bookmark)
        }

        context.delete(podcast)
        invalidateFeedIndex()
        persist()
    }

    // MARK: - Refreshing

    func refresh(_ podcast: Podcast) async {
        let feed = podcast.feedURL
        guard !refreshingFeeds.contains(feed) else { return }
        refreshingFeeds.insert(feed)
        defer { refreshingFeeds.remove(feed) }

        do {
            // Nil means the feed is byte-for-byte what we already have, so there is
            // nothing to parse, merge or save.
            guard let parsed = try await FeedService.loadIfChanged(feedURL: feed) else {
                podcast.lastRefreshed = .now
                FeedCache.markChecked(feed)
                return
            }

            // Feed metadata can change (renames, new art) — keep it current.
            podcast.title = parsed.title.isEmpty ? podcast.title : parsed.title
            if !parsed.author.isEmpty { podcast.author = parsed.author }
            if !parsed.summary.isEmpty { podcast.summary = parsed.summary }
            if let artwork = parsed.artworkURL { podcast.artworkURL = artwork }
            if let website = parsed.websiteURL { podcast.websiteURL = website }
            if !parsed.categories.isEmpty { podcast.categories = parsed.categories }
            // Written on every refresh, false included: a show that drops the tag
            // has stopped calling itself a serial, and this only ever nudges an
            // ordering, so there is nothing to protect by keeping the old value.
            podcast.isSerial = parsed.isSerial

#if DEBUG || PERF_LOGGING
            await Diagnostics.measure("merge \(podcast.title) (\(parsed.episodes.count) episodes)", threshold: 0.08) {
                await merge(parsed.episodes, into: podcast, isInitialImport: false)
            }
#else
            await merge(parsed.episodes, into: podcast, isInitialImport: false)
#endif
            podcast.lastRefreshed = .now
            FeedCache.markChecked(feed)
#if DEBUG || PERF_LOGGING
            Diagnostics.measure("persist \(podcast.title)", threshold: 0.08) {
                persist(invalidatingCounts: refreshingFeeds.count <= 1, feedURL: podcast.feedURL)
            }
#else
            persist(invalidatingCounts: refreshingFeeds.count <= 1, feedURL: podcast.feedURL)
#endif
            // Only now that its episodes are in. See `ParsedFeed.pendingValidators`.
            if let pending = parsed.pendingValidators {
                FeedCache.store(pending, for: feed)
            }
        } catch {
            errorMessage = "\(podcast.title): \(error.localizedDescription)"
        }
    }

    /// Pull-to-refresh for a single podcast, detached for the same reason as
    /// `refreshAllDetached`: the gesture's task is cancelled when the control
    /// retracts, which cancelled the feed request with it.
    func refreshDetached(_ podcast: Podcast) async {
        // Same accidental-gesture guard as the library list.
        if let last = FeedCache.lastChecked(podcast.feedURL),
           Date.now.timeIntervalSince(last) < Self.redundantRefreshWindow {
#if DEBUG || PERF_LOGGING
            Diagnostics.log("podcast refresh suppressed: \(podcast.title)")
#endif
            return
        }

        await Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refresh(podcast)
        }.value
    }

    /// Refreshes a single podcast when you open it, if it's gone stale.
    func refreshIfStale(_ podcast: Podcast, window: TimeInterval = 15 * 60) async {
        let cutoff = Date.now.addingTimeInterval(-window)
        guard (FeedCache.lastChecked(podcast.feedURL) ?? .distantPast) < cutoff else { return }
        await refresh(podcast)
    }

    /// Feeds refreshed within this window are skipped by an automatic refresh, so
    /// flicking in and out of the app doesn't re-request everything. Pull-to-refresh
    /// passes `force` to override it.
    static let refreshStalenessWindow: TimeInterval = 15 * 60

    /// Pull-to-refresh entry point.
    static let redundantRefreshWindow: TimeInterval = 30

    func refreshAllDetached(force: Bool = false, announce: Bool = false) async {
        if force, let last = lastRefreshedAll,
           Date.now.timeIntervalSince(last) < Self.redundantRefreshWindow {
#if DEBUG || PERF_LOGGING
            Diagnostics.log(String(
                format: "refresh suppressed, last sweep %.0fs ago",
                Date.now.timeIntervalSince(last)
            ))
#endif
            return
        }

#if DEBUG || PERF_LOGGING
        Diagnostics.log("refresh starting (force=\(force))")
#endif
        if let existing = refreshAllTask {
            await existing.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshAll(force: force, announce: announce)
        }
        refreshAllTask = task
        await task.value
        refreshAllTask = nil
    }

    func refreshAll(force: Bool = false, announce: Bool = false) async {
        guard let context, !isRefreshingAll else { return }
        refreshIsAnnounced = announce
        defer { refreshIsAnnounced = false }

        // Never refresh into an import that is still arriving.
        await SyncCoordinator.shared.awaitImportSettled()

        isRefreshingAll = true

        // One invalidation for the sweep rather than one per feed.
        LibraryMetrics.shared.beginBulkUpdate()
        defer {
            LibraryMetrics.shared.endBulkUpdate()
            isRefreshingAll = false
        }

        let descriptor = FetchDescriptor<Podcast>(sortBy: [SortDescriptor(\.sortIndex)])
        guard var podcasts = try? context.fetch(descriptor) else { return }

        if !force {
            // Every podcast, not just the ones set to pick up episodes on their own: a feed that
            // hasn't changed costs one conditional request, so there's no reason to leave the rest
            // going stale.
            let ignoring = FeedCache.feedsIgnoringValidators()
            let total = podcasts.count
            let now = Date.now
            podcasts = podcasts.filter { podcast in
                let window = FeedCache.refreshWindow(
                    base: Self.refreshStalenessWindow,
                    ignoringValidators: ignoring.contains(podcast.feedURL)
                )
                return (FeedCache.lastChecked(podcast.feedURL) ?? .distantPast) < now.addingTimeInterval(-window)
            }
            // Logged in release builds too. A sweep that finds nothing due returns
            // without a word, and from outside it is indistinguishable from one
            // that fetched everything and found nothing new.
            Diagnostics.log("sweep: \(podcasts.count) of \(total) feed(s) due")
#if DEBUG || PERF_LOGGING
            if !ignoring.isEmpty {
                Diagnostics.log("sweep: \(ignoring.count) feed(s) on the hourly window for ignoring validators")
            }
#endif
        }
        // Pull-to-refresh passes `force`, so asking by hand still asks
        // everything — the backoff only applies to sweeps nobody requested.
        guard !podcasts.isEmpty else { return }

        refreshTotal = podcasts.count
        refreshCompleted = 0
        hasCompletedSweep = true
        defer {
            refreshTotal = 0
            refreshCompleted = 0
#if DEBUG || PERF_LOGGING
            FeedFetchTally.report()
#endif
        }

        // One save for the sweep rather than one per feed.
        beginBatch()
        defer { endBatch() }

        // Four at a time.
        await withTaskGroup(of: Void.self) { group in
            var iterator = podcasts.makeIterator()
            let maxConcurrent = 4
            var running = 0

            while running < maxConcurrent, let podcast = iterator.next() {
                group.addTask { @MainActor in await self.refresh(podcast) }
                running += 1
            }
            while await group.next() != nil {
                refreshCompleted += 1
                if let podcast = iterator.next() {
                    group.addTask { @MainActor in await self.refresh(podcast) }
                }
            }
        }

        // Stamped here rather than in the defer above, so a sweep that refreshed nothing doesn't
        // count as one.
        lastRefreshedAll = .now

        // One recount for the whole sweep rather than one per feed.
        LibraryMetrics.shared.invalidate()
        AutomationEngine.shared.runMaintenance()
    }

#if DEBUG
    /// Test seam. `merge` is private and this behaviour is worth pinning down.
    func mergeForTesting(_ parsed: [ParsedEpisode], into podcast: Podcast) async {
        await merge(parsed, into: podcast, isInitialImport: false)
    }
#endif

    // MARK: - What counts as new

    /// How far back an episode that is not "new" by date still counts as recent
    /// enough to download.
    static let recentWindow: TimeInterval = 7 * 24 * 60 * 60

    /// Whether an episode the cache had not seen is new rather than old.
    nonisolated static func isNew(publishedAt: Date, previouslySeen: Date?) -> Bool {
        guard let previouslySeen else { return false }
        return publishedAt == .distantPast || publishedAt > previouslySeen
    }

    nonisolated static func isRecent(_ publishedAt: Date, now: Date) -> Bool {
        publishedAt != .distantPast && publishedAt > now.addingTimeInterval(-recentWindow)
    }

    /// The newest publish date a show has *had*, which is not the newest one in its feed.
    nonisolated static func latestPublished(in dates: [Date], now: Date = .now) -> Date? {
        dates.filter { $0 <= now }.max()
    }

    // MARK: - Episode merge

    /// Episodes per turn of the run loop.
    private static let mergeChunk = 30

    /// Hands the run loop an actual turn.
    private static func breathe() async {
        if UIApplication.shared.applicationState == .active {
            try? await Task.sleep(for: .milliseconds(1))
        } else {
            await Task.yield()
        }
    }

    /// How far down a feed corrections are still looked for. Incoming episodes are
    /// sorted newest first, so this is the most recent hundred.
    private static let metadataRefreshWindow = 100

    private func merge(
        _ parsed: [ParsedEpisode],
        into podcast: Podcast,
        isInitialImport: Bool
    ) async {
        guard let context else { return }

        // Identifiers only.
        let bounds = Episode.identityRange(feedURL: podcast.feedURL)
        let lower = bounds.lower
        let upper = bounds.upper
        var identifiers = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.id >= lower && $0.id < upper }
        )
        identifiers.propertiesToFetch = [\.id]

#if DEBUG || PERF_LOGGING
        let lookupStarted = CFAbsoluteTimeGetCurrent()
#endif
        var existing: [String: Episode] = [:]
        for episode in (try? context.fetch(identifiers)) ?? [] {
            existing[episode.id] = episode
        }

        // Everything the feed offers. A cap here made season tabs lie — a show
        // with seventeen seasons would keep only the newest few dozen episodes, so
        // most seasons appeared nearly empty.
        let incoming = parsed.sorted { $0.publishedAt > $1.publishedAt }

        // The listening for this show, ready to put back onto episodes as they are created.
        let stateDescriptor = FetchDescriptor<EpisodeState>(
            predicate: #Predicate<EpisodeState> { $0.id >= lower && $0.id < upper }
        )
        var savedState: [String: EpisodeState] = [:]
        for state in (try? context.fetch(stateDescriptor)) ?? [] {
            savedState[state.id] = state
        }
#if DEBUG || PERF_LOGGING
        // Logged apart from the loop below, which yields every `mergeChunk`
        // items and so measures wall clock rather than time spent. These two
        // fetches do not yield: whatever they cost, the screen waits for.
        let lookupMs = (CFAbsoluteTimeGetCurrent() - lookupStarted) * 1000
        if lookupMs > 4 {
            Diagnostics.log(String(
                format: "merge lookup %@: %d known, %d states in %.0fms — blocking",
                podcast.title, existing.count, savedState.count, lookupMs
            ))
        }
#endif

        // What this show had already published as of the last merge. Captured
        // before anything is written, because the value is updated at the end.
        let previouslySeen = podcast.lastSeenEpisodeDate

        var freshlyAdded: [Episode] = []
        var inserted = 0
        var handled = 0
#if DEBUG || PERF_LOGGING
        // Merges regressed from ~85ms to 1461ms on the same feed, and the two candidate
        // explanations need different fixes: more rows being touched, or the same rows costing more
        // to touch — the latter being what six new indexes would do, since every…
        let mergeStarted = CFAbsoluteTimeGetCurrent()
#endif

        for item in incoming {
            handled += 1
            if handled % Self.mergeChunk == 0 { await Self.breathe() }

            let id = Episode.identity(feedURL: podcast.feedURL, guid: item.guid)

            if let known = existing[id] {
                // Only the recent window is compared.
                guard handled <= Self.metadataRefreshWindow else { continue }

                // Refresh the fields a publisher might correct after release — but only where the
                // value actually differs.
                if known.podcastTitle != podcast.title { known.podcastTitle = podcast.title }
                if known.podcastAuthor != podcast.author { known.podcastAuthor = podcast.author }
                if known.podcastArtworkURL != podcast.artworkURL { known.podcastArtworkURL = podcast.artworkURL }

                if known.title != item.title { known.title = item.title }
                if known.summary != item.summary { known.summary = item.summary }
                if known.duration == 0, item.duration > 0 { known.duration = item.duration }
                if known.audioURL != item.audioURL { known.audioURL = item.audioURL }
                if let artwork = item.artworkURL, known.artworkURL != artwork {
                    known.artworkURL = artwork
                }
                if known.seasonNumber != item.seasonNumber { known.seasonNumber = item.seasonNumber }
                if known.chaptersURL != item.chaptersURL { known.chaptersURL = item.chaptersURL }
                if known.transcriptURL != item.transcriptURL { known.transcriptURL = item.transcriptURL }
                if known.transcriptType != item.transcriptType { known.transcriptType = item.transcriptType }
                if known.episodeNumber != item.episodeNumber { known.episodeNumber = item.episodeNumber }
                continue
            }

            let episode = Episode(
                guid: item.guid,
                feedURL: podcast.feedURL,
                title: item.title,
                audioURL: item.audioURL,
                publishedAt: item.publishedAt
            )
            episode.summary = item.summary
            episode.duration = item.duration
            episode.artworkURL = item.artworkURL
            episode.seasonNumber = item.seasonNumber
            episode.chaptersURL = item.chaptersURL
            episode.transcriptURL = item.transcriptURL
            episode.transcriptType = item.transcriptType
            episode.episodeNumber = item.episodeNumber
            episode.isExplicit = item.isExplicit
            episode.fileSize = item.byteLength
            // Copied, not related: the show lives in the synced store and this in
            // the local cache.
            episode.podcastTitle = podcast.title
            episode.podcastAuthor = podcast.author
            episode.podcastArtworkURL = podcast.artworkURL

            // Anything already known about this episode goes straight back on.
            let restored = savedState[episode.id]
            restored?.apply(to: episode)

            context.insert(episode)
            inserted += 1
            // Only genuinely new episodes count as new — one restored with a
            // played flag is not something to announce or auto-download.
            if restored == nil { freshlyAdded.append(episode) }
        }

#if DEBUG || PERF_LOGGING
        Diagnostics.log(String(
            // Two separate numbers, because they stopped meaning the same thing when episodes
            // started being restored: a row can be inserted into the cache and still be something
            // the listener has had for years.
            format: "merge detail %@: incoming=%d inserted=%d unseen=%d compared=%d loop=%.0fms",
            podcast.title,
            incoming.count,
            inserted,
            freshlyAdded.count,
            min(handled, Self.metadataRefreshWindow),
            (CFAbsoluteTimeGetCurrent() - mergeStarted) * 1000
        ))
#endif

        let newest = Self.latestPublished(in: parsed.map(\.publishedAt))
        podcast.lastSeenEpisodeDate = [podcast.lastSeenEpisodeDate, newest].compactMap { $0 }.max()

        // Subscribing shouldn't drag in the whole back catalogue.
        guard !isInitialImport else { return }

        // "New" means published since this show was last merged — not merely absent from the cache.
        let genuinelyNew = freshlyAdded.filter {
            Self.isNew(publishedAt: $0.publishedAt, previouslySeen: previouslySeen)
        }
        // Not new by the rule above, but recent enough that a show set to download would want it —
        // an episode dated before the newest one already seen, a bonus slipped in behind it, or one
        // the publisher dated oddly.
        let newIDs = Set(genuinelyNew.map(\.id))
        let recent = freshlyAdded.filter {
            !newIDs.contains($0.id)
                && !$0.isPlayed
                && Self.isRecent($0.publishedAt, now: .now)
        }
        AutomationEngine.shared.handleNewEpisodes(genuinelyNew, for: podcast, alsoDownload: recent)
    }

    /// Marking an episode played is three jobs — the flag, the save, and the
    /// auto-delete rule — and every entry point needs all three. They live together
    /// here because keeping them separate meant the checkmark in one screen tidied
    /// up after itself and the identical checkmark in another didn't.
    /// Takes every episode of a show off the Downloaded & Added shelf.
    ///
    /// Clears what was chosen — added, queued — and leaves downloads alone: a
    /// downloaded episode belongs on that shelf because the file is there, and
    /// deleting files is what Delete All Downloads is for. Removing an episode's
    /// place should never quietly remove its audio.
    ///
    /// Returns how many were changed.
    @discardableResult
    func clearShelf(of podcast: Podcast) async -> Int {
        guard let context else { return 0 }

        let prefix = Episode.identity(feedURL: podcast.feedURL, guid: "")
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
            episode.id.starts(with: prefix) && (episode.addedAt != nil || episode.isInQueue)
        })
        let pending = (try? context.fetch(descriptor)) ?? []
        guard !pending.isEmpty else { return 0 }

        beginBatch()
        LibraryMetrics.shared.beginBulkUpdate()

        var handled = 0
        for episode in pending {
            PlayerEngine.shared.removeFromQueue(episode)
            episode.setAdded(false)
            EpisodeStateSync.record(episode, in: context)
            handled += 1
            if handled % 50 == 0 { await Task.yield() }
        }

        LibraryMetrics.shared.endBulkUpdate()
        endBatch()
        LibraryMetrics.shared.invalidate(feedURL: podcast.feedURL)

#if DEBUG || PERF_LOGGING
        Diagnostics.log("cleared \(handled) from the shelf of \(podcast.title)")
#endif
        return handled
    }

    /// Marks an episode and everything the same show published before it.
    ///
    /// "Before" is by publish date, deliberately, not by position in whatever list
    /// the command was invoked from. Sorted newest-first, "everything above this"
    /// would mean the *newer* ones — the opposite of what anybody means by
    /// catching up — and the command would do two different things depending on a
    /// sort order chosen for unrelated reasons.
    ///
    /// Returns how many were actually changed.
    @discardableResult
    func markPlayedUpTo(_ episode: Episode) async -> Int {
        guard let context else { return 0 }

        let prefix = Episode.identity(feedURL: episode.feedURL, guid: "")
        let cutoff = episode.publishedAt
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { candidate in
            candidate.id.starts(with: prefix)
                && !candidate.isPlayed
                && candidate.publishedAt <= cutoff
        })

        let pending = (try? context.fetch(descriptor)) ?? []
        guard !pending.isEmpty else { return 0 }

        // One save for the lot. Each is a CloudKit export, and a deep archive can
        // put hundreds through here in a single tap.
        beginBatch()
        LibraryMetrics.shared.beginBulkUpdate()

        var handled = 0
        for candidate in pending {
            candidate.markPlayed(true)
            EpisodeStateSync.record(candidate, in: context)
            handled += 1
            // The run loop gets a turn: this is a foreground tap, and a show with
            // two thousand unplayed episodes would otherwise hold the main actor
            // for the duration.
            if handled % 50 == 0 { await Task.yield() }
        }

        LibraryMetrics.shared.endBulkUpdate()
        endBatch()
        LibraryMetrics.shared.invalidate(feedURL: episode.feedURL)

#if DEBUG || PERF_LOGGING
        Diagnostics.log("marked \(handled) played up to \(episode.title)")
#endif
        return handled
    }

    /// Adds an episode to the shelf, or takes it off.
    func setAdded(_ episode: Episode, _ added: Bool) {
        episode.setAdded(added)

        // The show's Auto Download setting applies however an episode reaches the shelf, not only
        // when a feed refresh puts it there.
        if added { AutomationEngine.shared.didAddByHand(episode, in: context) }

        if !added,
           let podcast = podcast(for: episode),
           let context,
           ContinueListening.entry(for: podcast, in: context)?.episode.id == episode.id {
            podcast.lastPlayedAt = nil
        }

        persist(invalidatingCounts: false)
        LibraryMetrics.shared.invalidate(feedURL: episode.feedURL)
        ContinueListeningStore.shared.invalidate()
    }

    /// Drops a show from Continue Listening until it is played again.
    func dismissFromContinueListening(_ podcast: Podcast) {
        podcast.lastPlayedAt = nil
        persist(invalidatingCounts: false)
        LibraryMetrics.shared.invalidate(feedURL: podcast.feedURL)
    }

    func setPlayed(_ episode: Episode, _ played: Bool) {
        episode.markPlayed(played)
        recordState(of: episode)
        persist(invalidatingCounts: false)
        LibraryMetrics.shared.invalidate(feedURL: episode.feedURL)
        if played {
            AutomationEngine.shared.episodeDidFinish(episode, context: nil)
        }
    }

    // MARK: - Bookmarks

    /// Saving the same second twice is almost always a double tap, so the existing
    /// bookmark wins rather than stacking duplicates a second apart.
    func addBookmark(to episode: Episode, at position: Double) {
        guard let context else { return }
        let rounded = (position * 10).rounded() / 10
        guard !bookmarks(for: episode).contains(where: { abs($0.position - rounded) < 1 }) else { return }

        let bookmark = Bookmark(position: rounded, episodeID: episode.id)
        context.insert(bookmark)
        persist(invalidatingCounts: false)
    }

    func removeBookmark(_ bookmark: Bookmark) {
        guard let context else { return }
        context.delete(bookmark)
        persist(invalidatingCounts: false)
    }

    // MARK: - Organising

    func togglePin(_ podcast: Podcast) {
        let willPin = !podcast.isPinned
        // Ask SQLite for the highest order rather than faulting in every podcast
        // in the library — that fetch ran on the main thread during the tap.
        if willPin, let context {
            var top = FetchDescriptor<Podcast>(
                predicate: #Predicate { $0.isPinned },
                sortBy: [SortDescriptor(\.pinnedOrder, order: .reverse)]
            )
            top.fetchLimit = 1
            let highest = (try? context.fetch(top))?.first?.pinnedOrder ?? -1
            podcast.pinnedOrder = highest + 1
        }
        podcast.isPinned = willPin
        persist(invalidatingCounts: false)
    }

    func move(_ podcast: Podcast, to folder: Folder?) {
        podcast.folder = folder
        persist(invalidatingCounts: false)
    }

    func folder(named name: String) -> Folder? {
        guard let context else { return nil }
        let descriptor = FetchDescriptor<Folder>(predicate: #Predicate { $0.name == name })
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    func createFolder(name: String, symbol: String, tint: TintName, podcasts: [Podcast] = []) -> Folder? {
        guard let context else { return nil }
        let descriptor = FetchDescriptor<Folder>()
        let index = ((try? context.fetch(descriptor))?.map(\.sortIndex).max() ?? -1) + 1
        let folder = Folder(name: name, symbol: symbol, tintName: tint.rawValue, sortIndex: index)
        context.insert(folder)
        for podcast in podcasts { podcast.folder = folder }
        persist()
        return folder
    }

    /// Deletes the folder but keeps its podcasts, which return to the top level.
    func deleteFolder(_ folder: Folder) {
        guard let context else { return }
        for podcast in folder.podcasts { podcast.folder = nil }
        context.delete(folder)
        persist()
    }

    @discardableResult
    func createPlaylist(name: String, symbol: String, tint: TintName) -> Playlist? {
        guard let context else { return nil }
        let descriptor = FetchDescriptor<Playlist>()
        let index = ((try? context.fetch(descriptor))?.map(\.sortIndex).max() ?? -1) + 1
        let playlist = Playlist(name: name, symbol: symbol, tintName: tint.rawValue, sortIndex: index)
        context.insert(playlist)
        persist()
        return playlist
    }

    func deletePlaylist(_ playlist: Playlist) {
        guard let context else { return }
        context.delete(playlist)
        persist()
    }

    func save() {
        persist()
    }

    /// Writes a settings change without dropping the library's cached counts, and without doing it
    /// inside the animation that the switch is in the middle of.
    func saveSettings() {
        guard !settingsSavePending else { return }
        settingsSavePending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            settingsSavePending = false
            persist(invalidatingCounts: false)
        }
    }

    // MARK: - Batching

    /// Defers routine saves until the matching `endBatch()`.
    func beginBatch() {
        batchDepth += 1
    }

    func endBatch() {
        batchDepth = max(batchDepth - 1, 0)
        if batchDepth == 0 { flush() }
    }

    /// Writes pending changes regardless of batching.
    func flush() {
        try? context?.save()
        LibraryMetrics.shared.invalidate()
    }

    /// Saves unless a batch is in progress. Everything routine goes through here.
    /// Mirrors one episode's listening into the record that syncs it.
    func recordState(of episode: Episode) {
        guard let context else { return }
        EpisodeStateSync.record(episode, in: context)
    }

    private func persist(invalidatingCounts: Bool = true, feedURL: String? = nil) {
        guard batchDepth == 0 else { return }
        try? context?.save()
        // Counts derive from episodes. Pinning, reordering and folder moves can't
        // change one, and recounting on those made the tap animation stutter
        // while every visible cell re-queried.
        guard invalidatingCounts else { return }

        // Refreshing one show changes one show's counts. Dropping all of them sent
        // every visible tile back for a fresh answer.
        if let feedURL {
            LibraryMetrics.shared.invalidate(feedURL: feedURL)
        } else {
            LibraryMetrics.shared.invalidate()
        }
    }

    // MARK: - Artwork

    /// Decodes the covers most likely to be looked at, so a cold launch isn't a screenful of
    /// placeholders fading in one by one.
    func prefetchVisibleArtwork() async {
        let urls = orderedCoverURLs()
        guard !urls.isEmpty else {
            // Nothing to wait for; an empty library must not sit behind a logo.
            LaunchGate.shared.lower()
            return
        }

#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
#endif
        let visible = Array(urls.prefix(Self.revealCount))
        await Self.warmCovers(visible, memoryBudget: visible.count)
#if DEBUG || PERF_LOGGING
        Diagnostics.log(String(
            format: "warmed %d visible covers in %.0fms", visible.count,
            (CFAbsoluteTimeGetCurrent() - started) * 1000
        ))
#endif
        LaunchGate.shared.lower()
    }

    /// The art the queue will want, which nothing else warms.
    func prefetchQueueArtwork(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
#endif
        await Self.warmCovers(Array(urls.prefix(12)), memoryBudget: 12)
#if DEBUG || PERF_LOGGING
        Diagnostics.log(String(
            format: "warmed %d queue covers in %.0fms", min(urls.count, 12),
            (CFAbsoluteTimeGetCurrent() - started) * 1000
        ))
#endif
    }

    /// Everything else, once the screen is presentable and the sweeps are done.
    func prefetchRemainingArtwork() async {
        let urls = orderedCoverURLs()
        let remaining = Array(urls.dropFirst(Self.revealCount))
        guard !remaining.isEmpty else { return }

#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
#endif
        await Self.warmCovers(
            remaining,
            memoryBudget: max(0, ArtworkCache.warmableCoverCount - Self.revealCount)
        )
#if DEBUG || PERF_LOGGING
        Diagnostics.log(String(
            format: "warmed remaining %d covers in %.0fms", remaining.count,
            (CFAbsoluteTimeGetCurrent() - started) * 1000
        ))
#endif
    }

    /// Pinned first, because that is what Home puts at the top and therefore what
    /// is still a white square while the rest is being warmed.
    private func orderedCoverURLs() -> [URL] {
        let descriptor = FetchDescriptor<Podcast>(sortBy: [SortDescriptor(\.sortIndex)])
        guard let podcasts = try? context?.fetch(descriptor) else { return [] }
        let ordered = podcasts.filter(\.isPinned) + podcasts.filter { !$0.isPinned }
        return ordered.compactMap(\.artworkImageURL)
    }

    /// Covers warmed at once.
    private nonisolated static let warmWidth = 6

    /// Roughly a screenful of a three-across grid, plus a row of slack for the
    /// scroll that follows.
    private static let revealCount = 12

    @concurrent
    private nonisolated static func warmCovers(_ urls: [URL], memoryBudget: Int) async {
        await withTaskGroup(of: Void.self) { group in
            var next = 0

            func enqueue(_ url: URL, toMemory: Bool) {
                group.addTask {
                    if toMemory {
                        _ = await ArtworkCache.shared.image(for: url, maxPixelSize: ArtworkCache.thumbnailPixels)
                        _ = await ArtworkCache.shared.image(for: url, maxPixelSize: ArtworkCache.rowPixels)
                    } else {
                        await ArtworkCache.shared.prefetchToDisk(for: url, maxPixelSize: ArtworkCache.thumbnailPixels)
                        await ArtworkCache.shared.prefetchToDisk(for: url, maxPixelSize: ArtworkCache.rowPixels)
                    }
                }
            }

            while next < urls.count, next < warmWidth {
                enqueue(urls[next], toMemory: next < memoryBudget)
                next += 1
            }

            // One in, one out: keeps six in flight rather than starting a hundred.
            while await group.next() != nil {
                if Task.isCancelled { return }
                guard next < urls.count else { continue }
                enqueue(urls[next], toMemory: next < memoryBudget)
                next += 1
            }
        }
    }

    // MARK: - Helpers


    private func allPodcasts() -> [Podcast] {
        guard let context else { return [] }
        return (try? context.fetch(FetchDescriptor<Podcast>())) ?? []
    }

    private func nextSortIndex() -> Int {
        (allPodcasts().map(\.sortIndex).max() ?? -1) + 1
    }

    /// Feed URLs vary by scheme and trailing slash; normalise so re-subscribing is
    /// idempotent. Pure string work, so callers off the main actor can use it too.
    nonisolated static func normalize(_ feedURL: String) -> String {
        var value = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("feed://") {
            value = "https://" + value.dropFirst("feed://".count)
        }
        if value.hasPrefix("itpc://") {
            value = "https://" + value.dropFirst("itpc://".count)
        }
        if !value.contains("://") {
            value = "https://" + value
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }
}
