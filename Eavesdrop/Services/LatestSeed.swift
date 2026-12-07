#if DEBUG
import Foundation
import SwiftData

/// Fills the store with a Latest screen of a given size, so the hang that only happens on a full
/// one can be reproduced without a real library.
enum LatestSeed {
    @MainActor
    static func runIfRequested(container: ModelContainer) {
        let arguments = UserDefaults.standard
        let count = arguments.integer(forKey: "SeedLatest")
        guard count > 0 else { return }
        let outstanding = max(0, arguments.integer(forKey: "SeedLatestOutstanding"))
        seed(count: count, outstanding: outstanding, into: container.mainContext)
        // The dock only folds with the bars unpinned, and the switch for that
        // lives in `AppSettings` rather than `UserDefaults` — four screens deep,
        // which is no way to set up a measurement that has to be repeatable.
        if arguments.object(forKey: "SeedUnpinBar") != nil {
            let unpin = arguments.bool(forKey: "SeedUnpinBar")
            AppSettings.current(in: container.mainContext).pinPlayerBar = !unpin
            try? container.mainContext.save()
            Diagnostics.log("seed: bars \(unpin ? "unpinned, so the dock will fold on scroll" : "pinned, so it will not")")
        }
    }

    @MainActor
    static func seed(count: Int, outstanding: Int, into context: ModelContext) {
        let started = CFAbsoluteTimeGetCurrent()
        let queueAlternate = UserDefaults.standard.bool(forKey: "SeedQueueAlternate")
        let partHeard = UserDefaults.standard.bool(forKey: "SeedStarted")
        // A real file to play, so the states that only exist during playback can be reached at all.
        let playableAudio = UserDefaults.standard.string(forKey: "SeedAudioURL")
        // A file already sitting in the downloads directory, put there from the host.
        let localFile = UserDefaults.standard.string(forKey: "SeedLocalFile")
        // Torn down first so a re-launch measures the same screen rather than an
        // accumulating one.
        try? context.delete(model: Episode.self)
        try? context.delete(model: Podcast.self)

        let shows = 40
        for show in 0..<shows {
            let podcast = Podcast(
                feedURL: feedURL(show),
                title: "Seeded Show \(show + 1)",
                author: "Seed",
                summary: "A stand-in show for measuring Latest."
            )
            context.insert(podcast)
        }

        // Spread across the window rather than bunched: the screen groups by day,
        // and one day holding everything would measure a different shape from the
        // one that fails.
        let days = Int(LatestEpisodes.window / 86_400)
        let now = Date.now
        for index in 0..<count {
            let day = index % days
            let published = now.addingTimeInterval(
                -Double(day) * 86_400 - Double(index % 3_600)
            )
            let show = index % shows
            let episode = Episode(
                guid: "seed-\(index)",
                feedURL: feedURL(show),
                title: "Seeded episode \(index + 1) of a fortnight that has to draw all at once",
                audioURL: playableAudio.map { $0 } ?? "https://example.invalid/seed/\(index).mp3",
                publishedAt: published
            )
            episode.duration = Double(600 + index % 3_000)
            // Every other one queued, so a screen shows the shelf's two states side by side — the
            // pill with its tick and the pill without it — and a change that moves one of them is
            // visible in one screenshot rather than in two taken a menu apart.
            if partHeard, index % 3 == 1 {
                episode.playbackPosition = episode.duration * 0.4
            }
            if queueAlternate, index.isMultiple(of: 2) {
                episode.isInQueue = true
                episode.queueOrder = index
            }
            episode.summary = String(repeating: "Notes for the seeded episode. ", count: 4)
            if let localFile {
                episode.localFileName = localFile
                episode.downloadStatus = .downloaded
                episode.downloadedAt = .now
            }
            // The newest are the ones left outstanding, so Not Played shows a
            // plausible screen rather than a scattering down the whole fortnight.
            if index >= outstanding {
                if index.isMultiple(of: 2) {
                    episode.isPlayed = true
                    episode.playedAt = published
                } else {
                    episode.dismissedAt = published
                }
            }
            context.insert(episode)
        }
        try? context.save()
        Diagnostics.log(String(
            format: "seed: %d episodes across %d shows, %d outstanding, in %.0fms",
            count, shows, outstanding, (CFAbsoluteTimeGetCurrent() - started) * 1000
        ))
    }

    private static func feedURL(_ show: Int) -> String {
        "https://example.invalid/seed/show-\(show).xml"
    }
}
#endif
