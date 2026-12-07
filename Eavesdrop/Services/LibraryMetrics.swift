import Foundation
import Observation
import SwiftData

/// Per-podcast counts for the library grid and list.
@MainActor
@Observable
final class LibraryMetrics {
    static let shared = LibraryMetrics()

    private(set) var generation = 0

    @ObservationIgnored private var context: ModelContext?
    // Untracked: mutated while cells are being laid out.
    @ObservationIgnored private var shelfUnplayed: [String: Int] = [:]
    @ObservationIgnored private var downloaded: [String: Int] = [:]

    private init() {}

    func configure(context: ModelContext) {
        self.context = context
        invalidate()
    }

    /// Nesting depth of `beginBulkUpdate()`. Above zero, cache entries are still
    /// dropped but views are not told until the run finishes.
    @ObservationIgnored private var bulkDepth = 0
    @ObservationIgnored private var bulkTouched = false

    /// Collapses a sweep's worth of invalidations into one.
    func beginBulkUpdate() { bulkDepth += 1 }

    func endBulkUpdate() {
        bulkDepth = max(0, bulkDepth - 1)
        guard bulkDepth == 0, bulkTouched else { return }
        bulkTouched = false
        generation &+= 1
#if DEBUG || PERF_LOGGING
        // Logged like the others: this path bumps without going through
        // `notifyInvalidated`, so a log that only watched there showed the
        // generation moving with nothing accounting for it.
        Diagnostics.log("metrics invalidated -> generation \(generation) by bulk update ending")
#endif
    }

    private func notifyInvalidated(from caller: String = "") {
        if bulkDepth > 0 {
            bulkTouched = true
        } else {
            generation &+= 1
#if DEBUG || PERF_LOGGING
            // Every visible tile reads `generation`, and so does the podcast page's derivation key,
            // so a bump is never cheap.
            Diagnostics.log("metrics invalidated -> generation \(generation) by \(caller)")
#endif
        }
    }

    func invalidate(caller: String = "\(#fileID):\(#line)") {
        if warmTask != nil { warmInvalidatedAll = true }
        shelfUnplayed.removeAll(keepingCapacity: true)
        downloaded.removeAll(keepingCapacity: true)
        notifyInvalidated(from: caller)
    }

    /// Drops one show's cached counts and leaves every other show warm. Marking a
    /// single episode played shouldn't make every visible tile re-run its queries.
    func invalidate(feedURL: String, caller: String = "\(#fileID):\(#line)") {
        if warmTask != nil { warmDirtyFeeds.insert(feedURL) }
        shelfUnplayed.removeValue(forKey: feedURL)
        downloaded.removeValue(forKey: feedURL)
        notifyInvalidated(from: caller)
    }

    /// Unplayed episodes you've actually taken on — downloaded, added, or queued.
    func unplayedCount(for podcast: Podcast) -> Int {
        _ = generation
        let feed = podcast.feedURL
        if let cached = shelfUnplayed[feed] { return cached }

        // A cold cache means the whole grid is about to ask, so answer for all of it at once.
        if shelfUnplayed.isEmpty {
            // Kicked off, not waited on. Doing it here cost 292ms of main thread on
            // a cold cache; the badge simply appears a beat later instead, which
            // nobody notices, and the scroll never stalls.
            startWarmingUnplayedCounts()
            return 0
        }

        let onShelf = DownloadStatus.downloaded.rawValue
        let prefix = Episode.identity(feedURL: feed, guid: "")
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { episode in
                episode.id.starts(with: prefix)
                    && !episode.isPlayed
                    && (episode.addedAt != nil
                        || episode.isInQueue
                        || episode.downloadStatusRaw == onShelf)
            }
        )
#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
        let value = (try? context?.fetchCount(descriptor)) ?? 0
        Self.missCount += 1
        Self.missTime += CFAbsoluteTimeGetCurrent() - started
        if Self.missCount % 20 == 0 {
            Diagnostics.log(String(
                format: "unplayed count misses=%d total=%.0fms avg=%.1fms",
                Self.missCount, Self.missTime * 1000, Self.missTime * 1000 / Double(Self.missCount)
            ))
        }
#else
        let value = (try? context?.fetchCount(descriptor)) ?? 0
#endif
        shelfUnplayed[feed] = value
        return value
    }

    /// Outside the diagnostics conditional deliberately — it is real behaviour,
    /// not instrumentation, and having it inside meant a release build without
    /// PERF_LOGGING did not compile at all.
    @ObservationIgnored private var warmTask: Task<Void, Never>?

    /// What was invalidated while a warm was still reading.
    @ObservationIgnored private var warmInvalidatedAll = false
    @ObservationIgnored private var warmDirtyFeeds: Set<String> = []

#if DEBUG || PERF_LOGGING
    nonisolated(unsafe) private static var missCount = 0
    nonisolated(unsafe) private static var missTime: Double = 0
#endif

    /// Tallies every show's unplayed count in one fetch.
    private func startWarmingUnplayedCounts() {
        guard warmTask == nil, let container = context?.container else { return }

        warmInvalidatedAll = false
        warmDirtyFeeds = []

        warmTask = Task { [weak self] in
#if DEBUG || PERF_LOGGING
            let started = CFAbsoluteTimeGetCurrent()
#endif
            let tally = await Self.tallyUnplayed(in: container)
#if DEBUG || PERF_LOGGING
            Diagnostics.log(String(
                format: "warmed %d unplayed counts off-main in %.0fms",
                tally.count, (CFAbsoluteTimeGetCurrent() - started) * 1000
            ))
#endif
            guard let self else { return }
            let everythingChanged = self.warmInvalidatedAll
            let changedFeeds = self.warmDirtyFeeds
            self.warmInvalidatedAll = false
            self.warmDirtyFeeds = []
            self.warmTask = nil

            if everythingChanged {
                // Read from a snapshot that is already out of date. Throwing it
                // away leaves the cache empty, so the nudge below makes the first
                // tile to ask start a fresh warm.
                self.generation &+= 1
                return
            }

            // Everything the warm saw, except the shows that changed while it
            // read. Those are left out so each is counted on demand, against the
            // current data.
            var current = tally
            for feed in changedFeeds { current.removeValue(forKey: feed) }
            self.shelfUnplayed = current
            // Nudges every tile to ask again now that there is an answer.
            self.generation &+= 1
        }
    }

    /// `@concurrent` is load-bearing: with SWIFT_APPROACHABLE_CONCURRENCY a nonisolated async
    /// function runs on whatever actor called it, and the caller here is the main one.
    @concurrent
    nonisolated static func tallyUnplayed(in container: ModelContainer) async -> [String: Int] {
        let context = ModelContext(container)

        // Shows with nothing unplayed still need an entry, or every one of them
        // would read as a cache miss and start another warm.
        var feedDescriptor = FetchDescriptor<Podcast>()
        feedDescriptor.propertiesToFetch = [\.feedURL]
        let feeds = (try? context.fetch(feedDescriptor))?.map(\.feedURL) ?? []
        // `uniquingKeysWith` rather than `uniqueKeysWithValues`, which traps on a repeated key.
        var tally = Dictionary(feeds.map { ($0, 0) }, uniquingKeysWith: { first, _ in first })

        let onShelf = DownloadStatus.downloaded.rawValue
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { episode in
                !episode.isPlayed
                    && (episode.addedAt != nil
                        || episode.isInQueue
                        || episode.downloadStatusRaw == onShelf)
            }
        )
        descriptor.propertiesToFetch = [\.id]

        guard let episodes = try? context.fetch(descriptor) else { return tally }
        for episode in episodes {
            guard let separator = episode.id.firstIndex(of: "\u{1}") else { continue }
            tally[String(episode.id[..<separator]), default: 0] += 1
        }

        return tally
    }

    func downloadedCount(for podcast: Podcast) -> Int {
        _ = generation
        let feed = podcast.feedURL
        if let cached = downloaded[feed] { return cached }

        let complete = DownloadStatus.downloaded.rawValue
        let prefix = Episode.identity(feedURL: feed, guid: "")
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { episode in
                episode.id.starts(with: prefix) && episode.downloadStatusRaw == complete
            }
        )
        let value = (try? context?.fetchCount(descriptor)) ?? 0
        downloaded[feed] = value
        return value
    }

    /// Folder totals reuse the per-podcast cache rather than querying again.
    func unplayedCount(for folder: Folder) -> Int {
        folder.podcasts.reduce(0) { $0 + unplayedCount(for: $1) }
    }
}
