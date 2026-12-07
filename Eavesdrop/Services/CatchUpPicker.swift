import Foundation
import SwiftData

/// Picks a few seasons worth going back to.
@MainActor
enum CatchUpPicker {
    /// How many cards a day. Three is a suggestion; a longer list is the thing
    /// this exists to avoid.
    static let cardCount = 3

    /// Below this many eligible shows the whole section is hidden, rather than
    /// showing the same few covers on a loop.
    static let minimumPool = 5
    /// The most unheard episodes a card may offer.
    private static let backlogLimit = 30

    /// Long enough that a show is genuinely out of mind rather than merely scrolled past.
#if PERF_LOGGING
    private static let settledFor: TimeInterval = 0
#else
    private static let settledFor: TimeInterval = 30 * 86_400
#endif
    /// A show that has been shown does not come back for this long — as a show,
    /// not as a season, or one with six seasons would own the section for a week.
    private static let restAfterShowing: TimeInterval = 14 * 86_400
    /// Playing from a card is the point of it; the season then goes away for a
    /// month rather than being offered again tomorrow.
    private static let restAfterPlaying: TimeInterval = 30 * 86_400

    /// One card: a season of a show, with the reason it is being offered.
    struct Card: Identifiable, Equatable {
        var feedURL: String
        var title: String
        var artworkURL: URL?
        /// Nil when the feed does not number its seasons, and the whole show is
        /// the unit instead.
        var season: Int?
        var episodeCount: Int
        var unplayedCount: Int
        /// True once some of the season has been heard, which changes both the
        /// label and where the description comes from.
        var isStarted: Bool
        /// Episode 1 of the season, or the next unplayed one if it has been
        /// started — the description that answers "what is this?".
        var summary: String

        var id: String { "\(feedURL)#\(season.map(String.init) ?? "all")" }

        /// "Season 2 · 8 episodes", or "Season 2 · 5 left" once it is started.
        /// No verb: a count of what is left already says to carry on, and says it
        /// in fewer words than any phrase.
        var label: String {
            // Pluralised by hand. The `^[…](inflect: true)` form is resolved by
            // `Text` from a literal; built into a `String` like this it arrives on
            // screen as its own markup, which is exactly what it did.
            let left = isStarted
                ? "\(unplayedCount) left"
                : "\(episodeCount) episode\(episodeCount == 1 ? "" : "s")"
            guard let season else { return left }
            return "Season \(season) · \(left)"
        }
    }

    // MARK: - Picking

    /// The day's cards, chosen once and kept for the rest of the day.
    private static func clearMarksFromTaps() {
        let flag = "catchUpTapMarksCleared"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.removeObject(forKey: playedKey)
        UserDefaults.standard.set(true, forKey: flag)
    }

    static func cards(in context: ModelContext, on date: Date = .now) -> [Card] {
        clearMarksFromTaps()
        let day = Self.day(for: date)
        if let cached = memo, cached.day == day { return cached.cards }

        if let stored = storedPick(), stored.day == day {
            let rebuilt = stored.ids.compactMap { card(forID: $0, in: context, now: date) }
            // Only if it is still a full hand.
            if rebuilt.count >= cardCount {
                memo = (day, rebuilt)
                return rebuilt
            }
        }

        let picked = choose(in: context, day: day, now: date)
        memo = (day, picked)
        storePick(day: day, ids: picked.map(\.id))
        for card in picked { noteShown(card.feedURL, on: date) }
        return picked
    }

    /// Rebuilds one card from the identifier the day's pick was stored as.
    private static func card(forID id: String, in context: ModelContext, now: Date) -> Card? {
        guard let separator = id.lastIndex(of: "#") else { return nil }
        let feed = String(id[id.startIndex..<separator])
        let seasonText = String(id[id.index(after: separator)...])
        let season = seasonText == "all" ? nil : Int(seasonText)

        let descriptor = FetchDescriptor<Podcast>(predicate: #Predicate { $0.feedURL == feed })
        guard let podcast = try? context.fetch(descriptor).first else { return nil }
        return makeCard(for: podcast, season: season, in: context, now: now)
    }

    /// Whether the section is worth offering at all. Deliberately the cheap half
    /// of the work — shows only, no episode fetches — because it runs to decide
    /// whether a tab appears.
    static func hasEnoughToOffer(in context: ModelContext, on date: Date = .now) -> Bool {
        clearMarksFromTaps()
        return eligibleShows(in: context, now: date).count >= minimumPool
    }

    private static var memo: (day: Int, cards: [Card])?

    /// Forgets the day's pick. For tests, and for the moment a card is played
    /// from — the section should not still be offering it.
    static func invalidate() { memo = nil }

    private static func choose(in context: ModelContext, day: Int, now: Date) -> [Card] {
        let shows = eligibleShows(in: context, now: now)
        guard shows.count >= minimumPool else { return [] }

        var cards: [Card] = []
        // Walked in the day's order and stopped as soon as there are enough, so
        // the episode fetches are counted in cards rather than in library size.
        for podcast in ordered(shows, day: day) {
            guard cards.count < cardCount else { break }
            if let card = bestSeason(of: podcast, in: context, now: now) {
                cards.append(card)
            }
        }
        return cards
    }

    /// Shows that have settled: added a while ago, not played lately, and not
    /// offered here recently.
    private static func eligibleShows(in context: ModelContext, now: Date) -> [Podcast] {
        guard let podcasts = try? context.fetch(FetchDescriptor<Podcast>()) else { return [] }
        let settled = now.addingTimeInterval(-settledFor)

        return podcasts.filter { podcast in
            guard podcast.dateAdded < settled else { return false }
            if let played = podcast.lastPlayedAt, played > settled { return false }
            if let shown = shownAt[podcast.feedURL],
               shown > now.addingTimeInterval(-restAfterShowing) { return false }
            return true
        }
    }

    /// The day's order: stable from the first hour to the last, different tomorrow.
    private static func ordered(_ shows: [Podcast], day: Int) -> [Podcast] {
        shows
            .map { (show: $0, key: mix(stableHash($0.feedURL) ^ UInt64(day))) }
            .sorted { left, right in
                if left.show.isSerial != right.show.isSerial { return left.show.isSerial }
                return left.key < right.key
            }
            .map(\.show)
    }

    /// The season worth offering, or nil when none of them is.
    private static func bestSeason(of podcast: Podcast, in context: ModelContext, now: Date) -> Card? {
        makeCard(for: podcast, season: nil, requiringSeason: false, in: context, now: now)
    }

    /// One card for a show: the season asked for, or the earliest that qualifies.
    private static func makeCard(
        for podcast: Podcast,
        season wanted: Int?,
        requiringSeason: Bool = true,
        in context: ModelContext,
        now: Date
    ) -> Card? {
        // Bound to locals: a predicate cannot reach into a tuple's members.
        let bounds = Episode.identityRange(feedURL: podcast.feedURL)
        let lower = bounds.lower
        let upper = bounds.upper
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.id >= lower && $0.id < upper },
            sortBy: [SortDescriptor(\.publishedAt, order: .forward)]
        )
        guard let episodes = try? context.fetch(descriptor), !episodes.isEmpty else { return nil }

        // A feed that numbers nothing is one bucket: the show itself.
        let bySeason = Dictionary(grouping: episodes) { $0.seasonNumber }
        let seasons = bySeason.keys.sorted { ($0 ?? .max) < ($1 ?? .max) }

        // Asked for a particular season: judge that one and no other.
        let candidates = requiringSeason ? [wanted] : seasons

        for season in candidates {
            guard let inSeason = bySeason[season] else { continue }
            let unplayed = inSeason.filter { !$0.isPlayed }
            guard unplayed.count >= 3 else { continue }
            // Small enough to be a suggestion rather than a back catalogue: the
            // first draft offered "Freakonomics Radio · 927 episodes", and fixing
            // only the unnumbered case then offered "Season 1 · 110".
            guard unplayed.count <= backlogLimit else { continue }

            let key = "\(podcast.feedURL)#\(season.map(String.init) ?? "all")"
            if let played = playedAt[key], played > now.addingTimeInterval(-restAfterPlaying) { continue }

            let started = unplayed.count < inSeason.count
            // Started: what to play next. Fresh: where it begins. Either way the
            // text describes the episode the card would take you to.
            let source = started ? unplayed.first : inSeason.first
            return Card(
                feedURL: podcast.feedURL,
                title: podcast.title,
                artworkURL: podcast.artworkImageURL,
                season: season,
                episodeCount: inSeason.count,
                unplayedCount: unplayed.count,
                isStarted: started,
                // Already plain: the parser runs every summary through
                // `HTMLText.plain` on the way in.
                summary: source?.summary.isEmpty == false ? source!.summary : podcast.summary
            )
        }
        return nil
    }

    // MARK: - History

    /// Kept in `UserDefaults` rather than the store: it is a handful of dates
    /// about how a screen behaved, not library data, and it should not sync — a
    /// card offered on the iPad is not one the phone has shown you.
    private static let shownKey = "revisitShownAt"
    private static let playedKey = "revisitPlayedAt"
    private static let pickKey = "revisitPickOfTheDay"

    private static func storedPick() -> (day: Int, ids: [String])? {
        guard let stored = UserDefaults.standard.dictionary(forKey: pickKey),
              let day = stored["day"] as? Int,
              let ids = stored["ids"] as? [String] else { return nil }
        return (day, ids)
    }

    private static func storePick(day: Int, ids: [String]) {
        UserDefaults.standard.set(["day": day, "ids": ids], forKey: pickKey)
    }

    private static var shownAt: [String: Date] {
        get { dates(forKey: shownKey) }
        set { store(newValue, forKey: shownKey) }
    }

    private static var playedAt: [String: Date] {
        get { dates(forKey: playedKey) }
        set { store(newValue, forKey: playedKey) }
    }

    private static func noteShown(_ feedURL: String, on date: Date) {
        var all = shownAt
        all[feedURL] = date
        shownAt = prune(all, before: date.addingTimeInterval(-restAfterShowing * 2))
    }

    /// Called when a card is played from, so its season stands down for a month.
    static func notePlayed(feedURL: String, season: Int?, on date: Date = .now) {
        var all = playedAt
        all["\(feedURL)#\(season.map(String.init) ?? "all")"] = date
        playedAt = prune(all, before: date.addingTimeInterval(-restAfterPlaying * 2))
        invalidate()
    }

    private static func dates(forKey key: String) -> [String: Date] {
        guard let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] else { return [:] }
        return raw.mapValues(Date.init(timeIntervalSince1970:))
    }

    private static func store(_ value: [String: Date], forKey key: String) {
        UserDefaults.standard.set(value.mapValues(\.timeIntervalSince1970), forKey: key)
    }

    /// Entries older than twice their own window are dead weight; dropping them
    /// keeps this from growing for the life of the app.
    private static func prune(_ all: [String: Date], before cutoff: Date) -> [String: Date] {
        all.filter { $0.value > cutoff }
    }

    // MARK: - Helpers

    /// Days since the epoch, in the reader's own calendar, so "a new day" means
    /// what it means locally rather than at UTC midnight.
    static func day(for date: Date) -> Int {
        let start = Calendar.current.startOfDay(for: date)
        return Int(start.timeIntervalSince1970 / 86_400)
    }

    /// FNV-1a, because `hashValue` is seeded per launch: using it would reshuffle
    /// the day's pick every time the app started, which is exactly what seeding
    /// from the date is meant to prevent.
    private static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return hash
    }

    /// A cheap avalanche, so neighbouring days do not produce neighbouring orders.
    private static func mix(_ value: UInt64) -> UInt64 {
        var x = value &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 30
        x = x &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 27
        return x
    }
}
