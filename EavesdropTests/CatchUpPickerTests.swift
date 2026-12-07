import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// What Revisit offers, and what it refuses to.
@MainActor
struct CatchUpPickerTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        CatchUpPicker.invalidate()
        // The surfacing history lives in UserDefaults, which is shared across a
        // test run; without this a passing test can fail because an earlier one
        // marked the same feed as shown.
        UserDefaults.standard.removeObject(forKey: "revisitShownAt")
        UserDefaults.standard.removeObject(forKey: "revisitPlayedAt")
        UserDefaults.standard.removeObject(forKey: "revisitPickOfTheDay")
        return ModelContext(container)
    }

    private let longAgo = Date(timeIntervalSince1970: 1_600_000_000)
    private var now: Date { longAgo.addingTimeInterval(200 * 86_400) }

    @discardableResult
    private func addShow(
        _ context: ModelContext,
        _ name: String,
        seasons: [Int: (episodes: Int, played: Int)] = [1: (5, 0)],
        added: Date? = nil,
        lastPlayed: Date? = nil,
        serial: Bool = false
    ) -> Podcast {
        let feed = "https://example.com/\(name).xml"
        let podcast = Podcast(feedURL: feed, title: name)
        podcast.dateAdded = added ?? longAgo
        podcast.lastPlayedAt = lastPlayed
        podcast.isSerial = serial
        context.insert(podcast)

        for (season, counts) in seasons {
            for index in 0..<counts.episodes {
                let episode = Episode(
                    guid: "\(name)-s\(season)e\(index)",
                    feedURL: feed,
                    title: "\(name) S\(season)E\(index)",
                    audioURL: "https://example.com/\(name)-\(season)-\(index).mp3",
                    publishedAt: longAgo.addingTimeInterval(Double(season * 100 + index) * 86_400)
                )
                episode.seasonNumber = season
                episode.summary = "Summary for \(name) S\(season)E\(index)"
                episode.isPlayed = index < counts.played
                context.insert(episode)
            }
        }
        return podcast
    }

    /// Enough shows to clear the minimum pool, so a test about one rule is not
    /// silently answered by that one.
    private func fillPool(_ context: ModelContext, except name: String = "") {
        for index in 0..<CatchUpPicker.minimumPool + 2 where "filler\(index)" != name {
            addShow(context, "filler\(index)")
        }
    }

    @Test("a settled show with an unplayed season is offered")
    func offersSettledShows() throws {
        let context = try makeContext()
        fillPool(context)

        let cards = CatchUpPicker.cards(in: context, on: now)
        #expect(cards.count == CatchUpPicker.cardCount)
        #expect(cards.allSatisfy { $0.unplayedCount >= 3 })
    }

    @Test("a show played recently is not offered")
    func skipsRecentlyPlayed() throws {
        let context = try makeContext()
        for index in 0..<8 {
            addShow(context, "recent\(index)", lastPlayed: now.addingTimeInterval(-86_400))
        }

        #expect(CatchUpPicker.cards(in: context, on: now).isEmpty)
    }

    @Test("a show added last week is not offered")
    func skipsNewlyAdded() throws {
        let context = try makeContext()
        for index in 0..<8 {
            addShow(context, "fresh\(index)", added: now.addingTimeInterval(-7 * 86_400))
        }

        #expect(CatchUpPicker.cards(in: context, on: now).isEmpty)
    }

    @Test("a season with fewer than three unplayed is not worth offering")
    func skipsNearlyFinishedSeasons() throws {
        let context = try makeContext()
        for index in 0..<8 {
            addShow(context, "nearly\(index)", seasons: [1: (5, 3)])
        }

        #expect(CatchUpPicker.cards(in: context, on: now).isEmpty)
    }

    @Test("a small library is not offered at all, rather than the same few covers")
    func hidesBelowTheMinimumPool() throws {
        let context = try makeContext()
        for index in 0..<(CatchUpPicker.minimumPool - 1) { addShow(context, "small\(index)") }

        #expect(CatchUpPicker.hasEnoughToOffer(in: context, on: now) == false)
        #expect(CatchUpPicker.cards(in: context, on: now).isEmpty)
    }

    @Test("the same day gives the same three, a later day gives a different order")
    func rotatesByDayAndHoldsWithinIt() throws {
        let context = try makeContext()
        for index in 0..<12 { addShow(context, "show\(index)") }

        let morning = CatchUpPicker.cards(in: context, on: now)
        CatchUpPicker.invalidate()
        let evening = CatchUpPicker.cards(in: context, on: now.addingTimeInterval(8 * 3_600))
        #expect(morning.map(\.id) == evening.map(\.id), "the day's pick must not move under the reader")

        // A fresh history, or the shows picked today would simply be excluded
        // tomorrow and prove nothing about the ordering.
        UserDefaults.standard.removeObject(forKey: "revisitShownAt")
        CatchUpPicker.invalidate()
        // The stored pick is keyed by day, so a later day recomputes on its own.
        let later = CatchUpPicker.cards(in: context, on: now.addingTimeInterval(40 * 86_400))
        #expect(later.map(\.id) != morning.map(\.id), "a different day should deal a different hand")
    }

    @Test("one card per show, however many seasons it has")
    func neverTwoSeasonsOfOneShow() throws {
        let context = try makeContext()
        addShow(context, "many", seasons: [1: (6, 0), 2: (6, 0), 3: (6, 0)])
        fillPool(context)

        let cards = CatchUpPicker.cards(in: context, on: now)
        #expect(Set(cards.map(\.feedURL)).count == cards.count)
    }

    @Test("the earliest unfinished season is the one offered")
    func picksTheEarliestUnfinishedSeason() throws {
        let context = try makeContext()
        addShow(context, "story", seasons: [1: (6, 6), 2: (6, 0), 3: (6, 0)])
        fillPool(context)

        var seen: CatchUpPicker.Card?
        for day in 0..<60 where seen == nil {
            UserDefaults.standard.removeObject(forKey: "revisitShownAt")
            UserDefaults.standard.removeObject(forKey: "revisitPickOfTheDay")
            CatchUpPicker.invalidate()
            let cards = CatchUpPicker.cards(in: context, on: now.addingTimeInterval(Double(day) * 86_400))
            seen = cards.first { $0.title == "story" }
        }

        #expect(seen?.season == 2, "season 1 is finished, so the story resumes at 2")
    }

    @Test("a started season counts what is left and describes the next episode")
    func startedSeasonsReadDifferently() throws {
        let context = try makeContext()
        addShow(context, "midway", seasons: [1: (8, 3)])
        fillPool(context)

        var card: CatchUpPicker.Card?
        for day in 0..<60 where card == nil {
            UserDefaults.standard.removeObject(forKey: "revisitShownAt")
            UserDefaults.standard.removeObject(forKey: "revisitPickOfTheDay")
            CatchUpPicker.invalidate()
            card = CatchUpPicker.cards(in: context, on: now.addingTimeInterval(Double(day) * 86_400))
                .first { $0.title == "midway" }
        }

        #expect(card?.isStarted == true)
        #expect(card?.unplayedCount == 5)
        #expect(card?.label.contains("5 left") == true)
        #expect(card?.summary.contains("S1E3") == true, "the next unplayed episode, not the first")
    }

    @Test("playing from a card takes that season out of rotation")
    func playedSeasonsStandDown() throws {
        let context = try makeContext()
        addShow(context, "played", seasons: [1: (6, 0)])
        fillPool(context)

        CatchUpPicker.notePlayed(feedURL: "https://example.com/played.xml", season: 1, on: now)

        for day in 0..<20 {
            UserDefaults.standard.removeObject(forKey: "revisitShownAt")
            UserDefaults.standard.removeObject(forKey: "revisitPickOfTheDay")
            CatchUpPicker.invalidate()
            let cards = CatchUpPicker.cards(in: context, on: now.addingTimeInterval(Double(day) * 86_400))
            #expect(cards.contains { $0.title == "played" } == false)
        }
    }

    @Test("serials are offered before standalone shows")
    func serialsComeFirst() throws {
        let context = try makeContext()
        for index in 0..<6 { addShow(context, "standalone\(index)") }
        for index in 0..<3 { addShow(context, "serial\(index)", serial: true) }

        let cards = CatchUpPicker.cards(in: context, on: now)
        #expect(cards.allSatisfy { $0.title.hasPrefix("serial") })
    }
}

extension CatchUpPickerTests {
    /// The case that forced this rule: a daily show numbers no seasons and has
    /// hundreds of unheard episodes, and one card offering all of them is a wall
    /// rather than a suggestion.
    @Test("a large backlog is not offered, numbered or not")
    func skipsOpenEndedFirehoses() throws {
        let context = try makeContext()
        for index in 0..<8 { addUnnumbered(context, "daily\(index)", episodes: 60) }

        #expect(CatchUpPicker.cards(in: context, on: now).isEmpty)
    }

    /// And what it must not catch: a limited series that never numbered its
    /// seasons is exactly what this is for.
    @Test("a short unnumbered series is still offered")
    func keepsShortUnnumberedSeries() throws {
        let context = try makeContext()
        for index in 0..<8 { addUnnumbered(context, "series\(index)", episodes: 8) }

        let cards = CatchUpPicker.cards(in: context, on: now)
        #expect(cards.count == CatchUpPicker.cardCount)
        #expect(cards.allSatisfy { $0.season == nil })
    }

    private func addUnnumbered(_ context: ModelContext, _ name: String, episodes: Int) {
        let feed = "https://example.com/\(name).xml"
        let podcast = Podcast(feedURL: feed, title: name)
        podcast.dateAdded = longAgo
        context.insert(podcast)

        for index in 0..<episodes {
            let episode = Episode(
                guid: "\(name)-\(index)",
                feedURL: feed,
                title: "\(name) \(index)",
                audioURL: "https://example.com/\(name)-\(index).mp3",
                publishedAt: longAgo.addingTimeInterval(Double(index) * 86_400)
            )
            episode.summary = "Episode \(index)"
            context.insert(episode)
        }
    }
}
