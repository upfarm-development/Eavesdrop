import Foundation
import Testing
@testable import Eavesdrop

/// "Episodes to keep" on a show set to Stream.
@MainActor
struct AutomaticShelfTests {
    private static let start = Date(timeIntervalSince1970: 1_770_000_000)

    /// `age` of 0 is the newest.
    private func episode(_ age: Int, played: Bool = false) -> Episode {
        let episode = Episode(
            guid: "ep\(age)",
            feedURL: "https://example.com/feed",
            title: "Episode \(age)",
            audioURL: "https://example.com/\(age).mp3",
            publishedAt: Self.start.addingTimeInterval(Double(-age) * 86_400)
        )
        episode.isPlayed = played
        return episode
    }

    private func playedIn(_ age: Int) -> Episode {
        let item = episode(age, played: true)
        item.addedAt = .now
        item.addedByPlay = true
        return item
    }

    @Test("episodes played into Yours beyond the limit are released, newest kept")
    func releasesPlayedBeyondLimit() {
        let held = (0..<5).map { playedIn($0) }

        let leaving = AutomationEngine.automaticOverflow(in: held, limit: 2, nowPlayingID: nil)

        #expect(Set(leaving.map(\.guid)) == ["ep2", "ep3", "ep4"])
    }

    @Test("files take the places; an older download-marked episode with no file is released")
    func filesOutrankPlaceholders() {
        let files = [episode(0), episode(2)]
        for item in files {
            item.addedAt = .now
            item.addedByDownload = true
            item.downloadStatus = .downloaded
        }
        // Arrived from another device: marked as put there by a download, with no
        // file and no transfer here. One sits between the two files by date.
        let between = episode(1), oldest = episode(3)
        for item in [between, oldest] {
            item.addedAt = .now
            item.addedByDownload = true
        }

        let leaving = AutomationEngine.automaticOverflow(
            in: files + [between, oldest], limit: 2, nowPlayingID: nil
        )

        #expect(Set(leaving.map(\.guid)) == ["ep1", "ep3"])
    }

    @Test("an episode added by hand is never released, and does not use a place")
    func leavesDeliberateAddsAlone() {
        let chosen = episode(3)
        chosen.setAdded(true)
        let held = [playedIn(0), playedIn(1), playedIn(2), chosen]

        let leaving = AutomationEngine.automaticOverflow(in: held, limit: 2, nowPlayingID: nil)

        #expect(leaving.map(\.guid) == ["ep2"])
        #expect(!leaving.contains { $0.id == chosen.id })
    }

    @Test("adding an episode that was played into Yours makes it deliberate")
    func addingClearsTheTag() {
        let item = playedIn(0)

        item.setAdded(true)

        #expect(!item.addedByPlay)
        #expect(!AutomationEngine.isAutomatic(item))
    }

    @Test("a part-heard episode and the one playing are kept")
    func keepsWhatIsInUse() {
        let partHeard = playedIn(3)
        partHeard.isPlayed = false
        partHeard.playbackPosition = 600
        let playing = playedIn(4)
        let held = [playedIn(0), playedIn(1), playedIn(2), partHeard, playing]

        let leaving = AutomationEngine.automaticOverflow(in: held, limit: 1, nowPlayingID: playing.id)

        #expect(Set(leaving.map(\.guid)) == ["ep1", "ep2"])
    }

    @Test("a queue suggestion that is not otherwise on the shelf counts")
    func releasesSuggestions() {
        let suggested = (0..<3).map { index -> Episode in
            let item = episode(index)
            item.isInQueue = true
            item.queuedAutomatically = true
            return item
        }

        let leaving = AutomationEngine.automaticOverflow(in: suggested, limit: 1, nowPlayingID: nil)

        #expect(Set(leaving.map(\.guid)) == ["ep1", "ep2"])
    }

    @Test("a suggestion the listener also added is theirs")
    func addedSuggestionsStay() {
        let item = episode(5)
        item.isInQueue = true
        item.queuedAutomatically = true
        item.addedAt = .now

        #expect(!AutomationEngine.isAutomatic(item))
    }

    @Test("no limit means nothing is released")
    func zeroKeepsEverything() {
        let held = (0..<4).map { playedIn($0) }

        #expect(AutomationEngine.automaticOverflow(in: held, limit: 0, nowPlayingID: nil).isEmpty)
    }
}
