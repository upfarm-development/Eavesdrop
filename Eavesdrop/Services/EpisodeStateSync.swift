import Foundation
import SwiftData

/// Keeps `EpisodeState` in step with the episodes it describes.
enum EpisodeStateSync {
    /// Brings one episode's state record up to date, immediately.
    @MainActor
    @discardableResult
    static func record(_ episode: Episode, in context: ModelContext) -> Bool {
        let id = episode.id
        var descriptor = FetchDescriptor<EpisodeState>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let existing = (try? context.fetch(descriptor))?.first

        guard episode.hasListeningState else {
            // Untouched again — unplayed, off the shelf. Keeping a record of that
            // is clutter, and it syncs.
            guard let existing else { return false }
            context.delete(existing)
            return true
        }

        if let existing {
            return existing.absorb(episode)
        }

        let state = EpisodeState(id: episode.id, feedURL: episode.feedURL)
        state.absorb(episode)
        context.insert(state)
        return true
    }

    @MainActor
    static func reconcileInBackground(container: ModelContainer) {
        Task(priority: .utility) {
            let changed = await reconcile(in: container)
#if DEBUG || PERF_LOGGING
            if changed.written > 0 || changed.removed > 0 {
                Diagnostics.log("episode state: wrote \(changed.written), removed \(changed.removed)")
            }
#endif
        }
    }

    /// `@concurrent` for the usual reason — a plain `nonisolated async` function
    /// inherits the caller's actor, and the caller is the main one.
    @concurrent
    static func reconcile(in container: ModelContainer) async -> (written: Int, removed: Int) {
        let context = ModelContext(container)

        // Only episodes the listener has touched. On a library of twenty thousand
        // this is a few hundred rows, which is the entire point.
        let downloaded = DownloadStatus.downloaded.rawValue
        let touched = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { episode in
            episode.isPlayed
                || episode.playbackPosition > 0
                || episode.addedAt != nil
                || episode.isInQueue
                || episode.downloadStatusRaw == downloaded
        })

        let episodes = (try? context.fetch(touched)) ?? []
        var states: [String: EpisodeState] = [:]
        for state in (try? context.fetch(FetchDescriptor<EpisodeState>())) ?? [] {
            // A duplicate key can exist, since CloudKit allows no unique
            // constraint; the newer record wins and the other is left for the
            // sweep that handles every other kind of duplicate.
            if let existing = states[state.id], existing.updatedAt >= state.updatedAt { continue }
            states[state.id] = state
        }

        var written = 0
        var handled: Set<String> = []

        for episode in episodes {
            handled.insert(episode.id)

            if let state = states[episode.id] {
                if state.absorb(episode) { written += 1 }
            } else {
                let state = EpisodeState(id: episode.id, feedURL: episode.feedURL)
                state.absorb(episode)
                context.insert(state)
                written += 1
            }
        }

        // State for an episode nobody has touched any more — unplayed again, taken
        // off the shelf — is just clutter that syncs.
        var removed = 0
        for (id, state) in states where !handled.contains(id) {
            context.delete(state)
            removed += 1
        }

        if written > 0 || removed > 0 { try? context.save() }
        return (written, removed)
    }
}
