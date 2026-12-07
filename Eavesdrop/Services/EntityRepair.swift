import Foundation
import SwiftData

/// Re-decodes text that an older version of the entity decoder stored raw.
enum EntityRepair {
    /// Versioned: if the decoder learns something new, a v2 can run again.
    private static let completionKey = "repair.entities.v1"

    @MainActor
    static func runIfNeeded(container: ModelContainer) {
        guard !UserDefaults.standard.bool(forKey: completionKey) else { return }

        Task {
            let repaired = await repair(in: container)
            UserDefaults.standard.set(true, forKey: completionKey)
#if DEBUG || PERF_LOGGING
            Diagnostics.log("entity repair rewrote \(repaired) rows")
#endif
        }
    }

    /// `@concurrent` for the usual reason: a plain `nonisolated async` function
    /// would inherit the main actor from its caller and do all of this in front
    /// of the person using the app.
    @concurrent
    private static func repair(in container: ModelContainer) async -> Int {
        let context = ModelContext(container)
        var repaired = 0

        // Only rows that could possibly change are fetched.
        let podcasts = FetchDescriptor<Podcast>(
            predicate: #Predicate { $0.title.contains("&") || $0.summary.contains("&") || $0.author.contains("&") }
        )
        for podcast in (try? context.fetch(podcasts)) ?? [] {
            if apply(HTMLText.plain(podcast.title), to: &podcast.title) { repaired += 1 }
            if apply(HTMLText.plain(podcast.summary), to: &podcast.summary) { repaired += 1 }
            if apply(HTMLText.plain(podcast.author), to: &podcast.author) { repaired += 1 }
        }

        var offset = 0
        let batch = 400
        while true {
            var descriptor = FetchDescriptor<Episode>(
                predicate: #Predicate { $0.title.contains("&") || $0.summary.contains("&") }
            )
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = batch

            let episodes = (try? context.fetch(descriptor)) ?? []
            if episodes.isEmpty { break }

            for episode in episodes {
                if apply(HTMLText.plain(episode.title), to: &episode.title) { repaired += 1 }
                if apply(HTMLText.plain(episode.summary), to: &episode.summary) { repaired += 1 }
            }
            try? context.save()

            // The predicate still matches rows this pass left alone — an
            // ampersand that isn't an entity, like "Ben & Jerry" — so the window
            // has to move past them rather than re-reading from the start.
            offset += batch
            await Task.yield()
        }

        try? context.save()
        return repaired
    }

    /// Assigns only when the value actually changed, so an untouched row is never
    /// written and never syncs.
    private static func apply(_ decoded: String, to stored: inout String) -> Bool {
        guard decoded != stored else { return false }
        stored = decoded
        return true
    }
}
