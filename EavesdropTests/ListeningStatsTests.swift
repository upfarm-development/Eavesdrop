import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// The arithmetic behind the stats screen.
@MainActor
struct ListeningStatsTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private let now = Date(timeIntervalSince1970: 1_780_000_000)

    @discardableResult
    private func finish(
        _ context: ModelContext,
        _ guid: String,
        daysAgo: Int,
        minutes: Double = 30
    ) -> Episode {
        let episode = Episode(
            guid: guid,
            feedURL: "https://example.com/show.xml",
            title: guid,
            audioURL: "https://example.com/\(guid).mp3",
            publishedAt: now
        )
        episode.podcastTitle = "Show"
        episode.duration = minutes * 60
        episode.isPlayed = true
        episode.playedAt = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now)
        context.insert(episode)
        return episode
    }

    @Test("only finished episodes count, and their durations add up")
    func totalsCoverFinishedEpisodes() throws {
        let context = try makeContext()
        finish(context, "one", daysAgo: 0, minutes: 30)
        finish(context, "two", daysAgo: 1, minutes: 45)

        // Started but never finished: it has no `playedAt`, so it is not history.
        let unfinished = Episode(
            guid: "three",
            feedURL: "https://example.com/show.xml",
            title: "three",
            audioURL: "https://example.com/three.mp3",
            publishedAt: now
        )
        unfinished.playbackPosition = 600
        context.insert(unfinished)

        let summary = ListeningStats.summary(in: context, now: now)
        #expect(summary.episodeCount == 2)
        #expect(summary.total == 75 * 60)
    }

    @Test("this week and this month count their own windows")
    func windowsAreSeparate() throws {
        let context = try makeContext()
        finish(context, "today", daysAgo: 0, minutes: 60)
        finish(context, "lastWeek", daysAgo: 10, minutes: 60)
        finish(context, "lastYear", daysAgo: 300, minutes: 60)

        let summary = ListeningStats.summary(in: context, now: now)
        #expect(summary.thisWeek == 3_600)
        #expect(summary.thisMonth == 7_200)
        #expect(summary.total == 3 * 3_600)
    }

    @Test("a streak is consecutive days, and a gap ends it")
    func streaksCountConsecutiveDays() throws {
        let context = try makeContext()
        for day in 0...3 { finish(context, "day\(day)", daysAgo: day) }
        // A gap at four, then two more days before it.
        finish(context, "older1", daysAgo: 5)
        finish(context, "older2", daysAgo: 6)

        let summary = ListeningStats.summary(in: context, now: now)
        #expect(summary.streak == 4, "today back to three days ago")
        #expect(summary.longestStreak == 4)
    }

    @Test("yesterday keeps a streak alive, since today is not over")
    func yesterdayCountsAsCurrent() throws {
        let context = try makeContext()
        finish(context, "yesterday", daysAgo: 1)
        finish(context, "before", daysAgo: 2)

        #expect(ListeningStats.summary(in: context, now: now).streak == 2)
    }

    @Test("a gap of two days ends the streak entirely")
    func staleStreaksAreZero() throws {
        let context = try makeContext()
        finish(context, "old", daysAgo: 3)

        #expect(ListeningStats.summary(in: context, now: now).streak == 0)
    }

    @Test("several episodes on one day are one day of the streak")
    func oneDayCountsOnce() throws {
        let context = try makeContext()
        finish(context, "morning", daysAgo: 0)
        finish(context, "afternoon", daysAgo: 0)
        finish(context, "evening", daysAgo: 0)

        let summary = ListeningStats.summary(in: context, now: now)
        #expect(summary.streak == 1)
        #expect(summary.episodeCount == 3)
    }

    @Test("the comparison is quiet when there is nothing to say")
    func comparisonStaysQuietWhenSmall() throws {
        #expect(ListeningStats.comparison(for: 60) == nil, "a minute is not worth a comparison")
    }

    @Test("the comparison holds for a day and changes with it")
    func comparisonRotatesDaily() throws {
        let total = 51 * 3_600.0
        // Both inside one local day: the earlier version added nine hours to a
        // timestamp that was already late in the evening, and compared Tuesday
        // with Wednesday.
        let day = Calendar.current.startOfDay(for: now)
        let morning = ListeningStats.comparison(for: total, on: day.addingTimeInterval(3_600))
        let evening = ListeningStats.comparison(for: total, on: day.addingTimeInterval(10 * 3_600))
        #expect(morning == evening, "it must not change while somebody is reading it")

        // Over a fortnight it should not be the same sentence every day, which is
        // exactly what always taking the largest yardstick produced.
        let fortnight = Set((0..<14).compactMap {
            ListeningStats.comparison(for: total, on: day.addingTimeInterval(Double($0) * 86_400))
        })
        #expect(fortnight.count > 1, "the line should not be fixed for ever at one total")
    }

    @Test("the comparison stays a number anybody can picture")
    func comparisonKeepsSaneMultiples() throws {
        // Every total from an hour to a thousand, on several days, must produce a
        // multiple small enough to mean something.
        for hours in stride(from: 1.0, through: 1_000, by: 7) {
            for day in 0..<5 {
                let line = ListeningStats.comparison(
                    for: hours * 3_600,
                    on: now.addingTimeInterval(Double(day) * 86_400)
                )
                guard let line, let number = Int(line.split(separator: " ")
                    .compactMap({ Int($0) }).first ?? 0) as Int? else { continue }
                #expect(number <= 60, "\(line) is not a picture, it is arithmetic")
            }
        }
    }

    @Test("durations read as hours and minutes")
    func durationsFormat() throws {
        #expect(ListeningStats.formatted(35 * 60) == "35m")
        #expect(ListeningStats.formatted(2 * 3_600) == "2h")
        #expect(ListeningStats.formatted(2 * 3_600 + 20 * 60) == "2h 20m")
    }
}


extension ListeningStatsTests {
    /// The chart's scales, which are all bucketed from one set of day totals.
    @Test("every scale buckets the same listening")
    func scalesCoverTheSameSeconds() throws {
        let context = try makeContext()
        finish(context, "today", daysAgo: 0, minutes: 60)
        finish(context, "yesterday", daysAgo: 1, minutes: 30)
        finish(context, "lastWeek", daysAgo: 9, minutes: 45)

        let summary = ListeningStats.summary(in: context, now: now)

        // A fortnight of days holds all three; so does a year of months.
        let days = ListeningStats.buckets(.days, from: summary, now: now)
        #expect(days.count == 14)
        #expect(days.map(\.seconds).reduce(0, +) == summary.total)

        let months = ListeningStats.buckets(.months, from: summary, now: now)
        #expect(months.map(\.seconds).reduce(0, +) == summary.total)
    }

    @Test("the scale walks round and comes back")
    func scalesCycle() throws {
        var scale = ListeningStats.Scale.days
        for _ in 0..<ListeningStats.Scale.allCases.count { scale = scale.next }
        #expect(scale == .days, "tapping through them all returns to where it started")
    }
}
