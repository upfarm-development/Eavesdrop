import CoreData
import Foundation
import Observation
import SwiftData

enum StoreMode: String, Sendable {
    /// Backed by CloudKit — the library follows you between devices.
    case cloudKit
    /// On-disk but device-only.
    case local
    /// The store couldn't be opened at all; nothing will persist.
    case memory
}

/// Owns iCloud sync status and the deduplication that stands in for the unique
/// constraints CloudKit doesn't allow.
@MainActor
@Observable
final class SyncCoordinator {
    static let shared = SyncCoordinator()

    /// Episode count as of the last completed sweep.
    @ObservationIgnored private static let lastSweptCountKey = "sync.lastSweptEpisodeCount"

#if DEBUG || PERF_LOGGING
    @ObservationIgnored fileprivate static var remoteChangeCount = 0
#endif

    private(set) var mode: StoreMode = .local
    private(set) var lastCheck: Date?
    private(set) var duplicatesResolved = 0

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var remoteChangeObserver: NSObjectProtocol?

    /// Set when CloudKit actually imports something. Duplicates cannot appear any
    /// other way, so this is what a sweep waits for.
    @ObservationIgnored private var remoteChangePending = false

    /// When the last import notification arrived, used to tell a burst of them
    /// from a lull.
    @ObservationIgnored private var lastRemoteChange: Date?

    /// Whether CloudKit says an import is currently running.
    private(set) var isImporting = false

    /// Whether any import has been seen this launch, which is what separates
    /// "iCloud has nothing for you" from "iCloud hasn't answered yet".
    private(set) var didObserveImport = false

    @ObservationIgnored private var configuredAt: Date?

    private init() {}

    func configure(context: ModelContext, mode: StoreMode) {
        self.context = context
        self.mode = mode
        self.configuredAt = .now

        guard mode == .cloudKit, remoteChangeObserver == nil else { return }

        NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: nil
        ) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import else { return }

            let running = event.endDate == nil
            Task { @MainActor in
                SyncCoordinator.shared.isImporting = running
                SyncCoordinator.shared.didObserveImport = true
#if DEBUG || PERF_LOGGING
                Diagnostics.log("cloudkit import \(running ? "started" : "finished")")
#endif
            }
        }

        // Core Data posts this when the CloudKit mirroring delegate has merged
        // imported records into the store. It fires often during a large import,
        // which is why the sweep debounces rather than reacting to each one.
        remoteChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: nil,
            queue: nil
        ) { _ in
            Task { @MainActor in
                SyncCoordinator.shared.remoteChangePending = true
                SyncCoordinator.shared.lastRemoteChange = .now
#if DEBUG || PERF_LOGGING
                // CloudKit merges its import into the view context on the main thread, and it does
                // so without telling the app.
                Self.remoteChangeCount += 1
                Diagnostics.log("remote change #\(Self.remoteChangeCount)")
#endif
            }
        }
    }

    /// Whether this device has an iCloud account signed in at all.
    var isSignedIntoICloud: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    var statusTitle: String {
        switch mode {
        case .cloudKit: "On"
        case .local: isSignedIntoICloud ? "Off" : "Not signed in"
        case .memory: "Unavailable"
        }
    }

    var statusDetail: String {
        switch mode {
        case .cloudKit:
            "Subscriptions, playback progress, folders, playlists and settings sync to your other devices."
        case .local:
            isSignedIntoICloud
                ? "Signed into iCloud, but this build has no iCloud container provisioned, so everything stays on this device."
                : "Sign into iCloud in the Settings app to sync your library across devices."
        case .memory:
            "The database couldn't be opened, so nothing is being saved. Reinstalling the app will rebuild it."
        }
    }

    /// Waits while CloudKit is importing, up to a limit.
    func awaitImportSettled(timeout: TimeInterval = 300) async {
        guard mode == .cloudKit, isImporting else { return }

        let startedAt = Date.now
        while isImporting, Date.now.timeIntervalSince(startedAt) < timeout {
            try? await Task.sleep(for: .milliseconds(500))
        }

        // A moment after the last event, so the final batch is merged into the
        // store before anything reads it.
        try? await Task.sleep(for: .seconds(2))

#if DEBUG || PERF_LOGGING
        Diagnostics.log(String(
            format: "waited %.1fs for import (%@)",
            Date.now.timeIntervalSince(startedAt),
            isImporting ? "gave up, still importing" : "finished"
        ))
#endif
    }

    /// What an empty library should be told about iCloud.
    enum RestoreState {
        /// Not syncing, so an empty library is simply empty.
        case notApplicable
        /// Signed in, but iCloud hasn't said anything yet.
        case checking
        /// Records are arriving.
        case importing
        /// iCloud answered and had nothing to restore.
        case nothingFound
    }

    /// How long to wait for iCloud to say something before concluding it has
    /// nothing. An import announces itself within a second or two of launch when
    /// there is anything to send.
    private static let restoreGrace: TimeInterval = 15

    var restoreState: RestoreState {
        guard mode == .cloudKit else { return .notApplicable }
        if isImporting { return .importing }
        if didObserveImport { return .nothingFound }

        let elapsed = configuredAt.map { Date.now.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        return elapsed < Self.restoreGrace ? .checking : .nothingFound
    }

    // MARK: - Deduplication

    /// Two devices can create the same podcast independently, since CloudKit has no unique
    /// constraints.
    private static let cooldown: TimeInterval = 60

    private var isRunning = false

    func deduplicate() async {
        // Only CloudKit can produce these duplicates, and the episode sweep reads
        // every row — far too expensive to run on a device-only library.
        guard mode == .cloudKit else { return }
        guard let context else { return }

        // Re-entry guard. Launch runs this, and the scene going active runs it
        // again moments later, so on a real library it was running twice at once —
        // measured at 15.3s and 15.1s overlapping on a single launch.
        guard !isRunning else { return }

        // Nothing produces new duplicates except a CloudKit import, so idle launches and
        // foregrounds now cost nothing at all — previously every one of them read all twenty
        // thousand episodes to find nothing.
        guard remoteChangePending || lastCheck == nil else { return }

        // A single import posts many notifications; one sweep covers the burst.
        if let lastCheck, Date.now.timeIntervalSince(lastCheck) < Self.cooldown { return }

        // The remote-change gate above isn't enough on its own: iCloud posts these constantly —
        // sixty in half a minute on a settled library — so in practice it let the sweep run on
        // every launch, where it read the whole store for 1.3 seconds and…
        let episodeCount = (try? context.fetchCount(FetchDescriptor<Episode>())) ?? -1
        let podcastCount = (try? context.fetchCount(FetchDescriptor<Podcast>())) ?? -1
        let signature = "\(episodeCount)/\(podcastCount)"
        let lastSwept = UserDefaults.standard.string(forKey: Self.lastSweptCountKey)
        if let lastSwept, lastSwept == signature {
#if DEBUG || PERF_LOGGING
            Diagnostics.log("dedupe skipped, library unchanged at \(signature)")
#endif
            return
        }

        isRunning = true
        remoteChangePending = false
        defer { isRunning = false }

        var removed = 0
        let settingsRemoved = collapseSettings(in: context)
        removed += settingsRemoved
        await Task.yield()
        let podcastsRemoved = collapsePodcasts(in: context)
        removed += podcastsRemoved
        await Task.yield()
        let episodesRemoved = await collapseEpisodes(in: context)
        removed += episodesRemoved

        if removed > 0 {
            try? context.save()
            duplicatesResolved += removed
        }
        lastCheck = .now
        // Recorded after the sweep, so the next launch can tell whether anything
        // new has arrived since this one looked.
        let sweptEpisodes = (try? context.fetchCount(FetchDescriptor<Episode>())) ?? -1
        let sweptPodcasts = (try? context.fetchCount(FetchDescriptor<Podcast>())) ?? -1
        UserDefaults.standard.set("\(sweptEpisodes)/\(sweptPodcasts)", forKey: Self.lastSweptCountKey)

#if DEBUG || PERF_LOGGING
        // The churn question is whether duplicates are being *re-created* or were swept once and
        // are gone.
        let episodes = (try? context.fetchCount(FetchDescriptor<Episode>())) ?? -1
        let podcasts = (try? context.fetchCount(FetchDescriptor<Podcast>())) ?? -1
        Diagnostics.log(
            "dedupe removed episodes=\(episodesRemoved) podcasts=\(podcastsRemoved) "
            + "settings=\(settingsRemoved); now episodes=\(episodes) podcasts=\(podcasts)"
        )
#endif
    }

    /// Finds the colliding identifiers without touching the main actor.
    @concurrent
    private nonisolated static func duplicatedEpisodeIDs(in container: ModelContainer) async -> [String] {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<Episode>()
        descriptor.propertiesToFetch = [\.id]

        guard let all = try? context.fetch(descriptor) else { return [] }

        var seen = Set<String>(minimumCapacity: all.count)
        var duplicated = Set<String>()
        for episode in all where !seen.insert(episode.id).inserted {
            duplicated.insert(episode.id)
        }
        return Array(duplicated)
    }

    private func collapseSettings(in context: ModelContext) -> Int {
        guard let all = try? context.fetch(FetchDescriptor<AppSettings>()), all.count > 1 else { return 0 }
        // Keep the first; the rest are duplicates from a concurrent first launch.
        for extra in all.dropFirst() {
            context.delete(extra)
        }
        return all.count - 1
    }

    private func collapsePodcasts(in context: ModelContext) -> Int {
        guard let all = try? context.fetch(FetchDescriptor<Podcast>()) else { return 0 }
        let groups = Dictionary(grouping: all) { LibraryStore.normalize($0.feedURL) }

        var removed = 0
        for (_, copies) in groups where copies.count > 1 {
            let ordered = copies.sorted { $0.dateAdded < $1.dateAdded }
            guard let keeper = ordered.first else { continue }

            for extra in ordered.dropFirst() {
                // Nothing to reassign: duplicate podcasts share a feed URL, and an
                // episode is keyed by feed URL and guid, so both copies already
                // point at the same episodes.

                keeper.isPinned = keeper.isPinned || extra.isPinned
                if keeper.folder == nil { keeper.folder = extra.folder }
                if keeper.artworkURL == nil { keeper.artworkURL = extra.artworkURL }
                for playlist in Array(extra.playlists) where !playlist.podcasts.contains(where: { $0 === keeper }) {
                    playlist.podcasts.append(keeper)
                }

                context.delete(extra)
                removed += 1
            }
        }
        return removed
    }

    private func collapseEpisodes(in context: ModelContext) async -> Int {
        // Detection happens off the main actor, and it is the expensive half.
        guard let container = context.container as ModelContainer? else { return 0 }
        let duplicated = await Self.duplicatedEpisodeIDs(in: container)
        guard !duplicated.isEmpty else { return 0 }

        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { duplicated.contains($0.id) }
        )
        descriptor.propertiesToFetch = [\.id]

        guard let all = try? context.fetch(descriptor) else { return 0 }
        let groups = Dictionary(grouping: all, by: \.id).filter { $0.value.count > 1 }
        guard !groups.isEmpty else { return 0 }

        var removed = 0
        var handled = 0
        for (_, copies) in groups {
            handled += 1
            // Merging touches every property of both copies, so this is where the
            // real work is. Hand the run loop a turn regularly.
            if handled % 25 == 0 { await Task.yield() }

            // Prefer whichever copy knows most about your listening.
            guard let keeper = copies.max(by: { progressScore($0) < progressScore($1) }) else { continue }

            for extra in copies where extra !== keeper {
                keeper.playbackPosition = max(keeper.playbackPosition, extra.playbackPosition)
                if extra.isPlayed && !keeper.isPlayed {
                    keeper.isPlayed = true
                    keeper.playedAt = extra.playedAt
                }
                if keeper.localFileName == nil, let name = extra.localFileName {
                    keeper.localFileName = name
                    keeper.downloadedAt = extra.downloadedAt
                    keeper.fileSize = extra.fileSize
                    keeper.downloadStatus = .downloaded
                }
                keeper.isInQueue = keeper.isInQueue || extra.isInQueue
                keeper.addedAt = [keeper.addedAt, extra.addedAt].compactMap { $0 }.min()

                context.delete(extra)
                removed += 1
            }
        }
        return removed
    }

    private func progressScore(_ episode: Episode) -> Double {
        var score = episode.playbackPosition
        if episode.isPlayed { score += 1_000_000 }
        if episode.isDownloaded { score += 100_000 }
        return score
    }
}
