import Foundation
import Testing
@testable import Eavesdrop

/// Which episodes the download rule gets to see.
struct NewEpisodeRuleTests {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private func days(_ count: Double) -> TimeInterval { count * 86_400 }

    @Test("newer than the last one seen is new")
    func newerIsNew() {
        let seen = now.addingTimeInterval(-days(3))
        #expect(LibraryStore.isNew(publishedAt: now, previouslySeen: seen))
    }

    @Test("dated before the newest one seen is not new by date")
    func backdatedIsNotNew() {
        let seen = now.addingTimeInterval(-days(1))
        #expect(!LibraryStore.isNew(publishedAt: now.addingTimeInterval(-days(2)), previouslySeen: seen))
    }

    @Test("an episode with no usable date counts as new once the show has history")
    func undatedIsNew() {
        #expect(LibraryStore.isNew(publishedAt: .distantPast, previouslySeen: now))
    }

    @Test("a show with no history has nothing new")
    func noBaselineIsNothingNew() {
        #expect(!LibraryStore.isNew(publishedAt: now, previouslySeen: nil))
        #expect(!LibraryStore.isNew(publishedAt: .distantPast, previouslySeen: nil))
    }

    @Test("recent covers the last week and not an undated episode")
    func recentWindow() {
        #expect(LibraryStore.isRecent(now.addingTimeInterval(-days(2)), now: now))
        #expect(!LibraryStore.isRecent(now.addingTimeInterval(-days(9)), now: now))
        #expect(!LibraryStore.isRecent(.distantPast, now: now))
    }

    @Test("an episode scheduled for the future is not remembered as seen")
    func futureDatesAreIgnored() {
        let dates = [now.addingTimeInterval(-days(1)), now.addingTimeInterval(days(30))]
        #expect(LibraryStore.latestPublished(in: dates, now: now) == now.addingTimeInterval(-days(1)))
        #expect(LibraryStore.latestPublished(in: [now.addingTimeInterval(days(2))], now: now) == nil)
    }

    @Test("with the future item ignored, a real new episode still counts")
    func futureItemDoesNotHideTheNextEpisode() {
        let seen = LibraryStore.latestPublished(
            in: [now.addingTimeInterval(-days(7)), now.addingTimeInterval(days(30))],
            now: now
        )
        #expect(LibraryStore.isNew(publishedAt: now.addingTimeInterval(-days(1)), previouslySeen: seen))
    }
}
