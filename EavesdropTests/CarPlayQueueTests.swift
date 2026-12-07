import Foundation
import Testing

@testable import Eavesdrop

/// What the car lines up behind the episode you tapped.
@MainActor
struct CarPlayQueueTests {
    private func episodes(_ count: Int) -> [Episode] {
        (0..<count).map {
            Episode(
                guid: "g\($0)",
                feedURL: "https://example.com/feed",
                title: "Episode \($0)",
                audioURL: "https://example.com/\($0).mp3",
                publishedAt: Date(timeIntervalSince1970: Double(1_000_000 - $0 * 100))
            )
        }
    }

    @Test("the tail starts after the tapped episode, never with it")
    func tailExcludesTheTappedEpisode() {
        let list = episodes(6)
        let following = CarPlayTabs.tail(after: 0, of: list, limit: 5)

        #expect(following.count == 5)
        #expect(following.first?.title == "Episode 1", "the tapped episode queued itself")
        #expect(following.last?.title == "Episode 5")
        #expect(!following.contains { $0.id == list[0].id })
    }

    @Test("the tail stops at the limit")
    func tailHonoursTheLimit() {
        let list = episodes(20)
        #expect(CarPlayTabs.tail(after: 0, of: list, limit: 5).count == 5)
        // A playlist passes its whole remainder rather than a show's five.
        #expect(CarPlayTabs.tail(after: 0, of: list, limit: 100).count == 19)
    }

    @Test("the last row queues nothing, and neither does a list of one")
    func tailIsEmptyAtTheEnd() {
        let list = episodes(4)
        #expect(CarPlayTabs.tail(after: 3, of: list, limit: 5).isEmpty)
        #expect(CarPlayTabs.tail(after: 0, of: episodes(1), limit: 5).isEmpty)
        // Past the end rather than at it, which a stale list could ask for.
        #expect(CarPlayTabs.tail(after: 9, of: list, limit: 5).isEmpty)
    }

    @Test("a tap in the middle carries on from where it was, not from the top")
    func tailFollowsTheTappedRow() {
        let list = episodes(10)
        let following = CarPlayTabs.tail(after: 4, of: list, limit: 3)

        #expect(following.map(\.title) == ["Episode 5", "Episode 6", "Episode 7"])
    }
}
