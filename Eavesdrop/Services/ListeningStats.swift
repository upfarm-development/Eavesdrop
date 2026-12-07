import Foundation
import SwiftData

/// What has been listened to, worked out in one pass.
@MainActor
enum ListeningStats {
    struct Entry: Identifiable, Sendable {
        var id: String
        var title: String
        var podcastTitle: String
        var feedURL: String
        var artworkURL: URL?
        var playedAt: Date
        var duration: Double
    }

    struct Summary: Sendable {
        var entries: [Entry] = []
        /// Total seconds of everything finished, ever.
        var total: Double = 0
        var thisWeek: Double = 0
        var thisMonth: Double = 0
        /// Days in a row ending today or yesterday.
        var streak: Int = 0
        var longestStreak: Int = 0
        /// Seconds against the day they were finished on. The chart buckets this
        /// into whichever scale is being looked at, so changing scale costs a walk
        /// over a few hundred days rather than another trip to the store.
        var secondsByDay: [Date: Double] = [:]
        var episodeCount: Int { entries.count }
        var showCount: Int { Set(entries.map(\.feedURL)).count }
    }

    /// Everything the screen shows, from one fetch and one walk.
    static func summary(in context: ModelContext, now: Date = .now) -> Summary {
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.playedAt != nil },
            sortBy: [SortDescriptor(\.playedAt, order: .reverse)]
        )
        // Only the columns the screen reads.
        descriptor.propertiesToFetch = [\.id, \.title, \.podcastTitle,
                                        \.artworkURL, \.podcastArtworkURL,
                                        \.playedAt, \.duration]
        guard let episodes = try? context.fetch(descriptor) else { return Summary() }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let monthAgo = calendar.date(byAdding: .month, value: -1, to: now) ?? now

        var summary = Summary()
        var secondsByDay: [Date: Double] = [:]

        for episode in episodes {
            guard let playedAt = episode.playedAt else { continue }
            // A feed that never said how long an episode is contributes to the
            // count and not to the clock, which is better than guessing.
            let seconds = max(episode.duration, 0)

            summary.entries.append(
                Entry(
                    id: episode.id,
                    title: episode.title,
                    podcastTitle: episode.podcastTitle,
                    feedURL: episode.feedURL,
                    artworkURL: episode.displayArtworkURL,
                    playedAt: playedAt,
                    duration: seconds
                )
            )

            summary.total += seconds
            if playedAt > weekAgo { summary.thisWeek += seconds }
            if playedAt > monthAgo { summary.thisMonth += seconds }
            secondsByDay[calendar.startOfDay(for: playedAt), default: 0] += seconds
        }

        let days = Set(secondsByDay.keys)
        summary.streak = currentStreak(days: days, today: today, calendar: calendar)
        summary.longestStreak = longestStreak(days: days, calendar: calendar)
        summary.secondsByDay = secondsByDay
        return summary
    }

    /// Days in a row, counted back from today.
    private static func currentStreak(days: Set<Date>, today: Date, calendar: Calendar) -> Int {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return 0 }
        var cursor = days.contains(today) ? today : yesterday
        guard days.contains(cursor) else { return 0 }

        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }

    private static func longestStreak(days: Set<Date>, calendar: Calendar) -> Int {
        var best = 0
        for day in days {
            // Only count from the start of a run, so each run is walked once.
            guard let before = calendar.date(byAdding: .day, value: -1, to: day),
                  !days.contains(before) else { continue }

            var run = 0
            var cursor = day
            while days.contains(cursor) {
                run += 1
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            best = max(best, run)
        }
        return best
    }

    // MARK: - The chart

    /// How far back a bar reaches. Tapping the chart walks around this.
    enum Scale: String, CaseIterable, Sendable {
        case days, weeks, months, years

        var title: String {
            switch self {
            case .days: "Last fortnight"
            case .weeks: "Last twelve weeks"
            case .months: "Last twelve months"
            case .years: "By year"
            }
        }

        var next: Scale {
            let all = Scale.allCases
            let index = all.firstIndex(of: self) ?? 0
            return all[(index + 1) % all.count]
        }

        /// How many buckets, and what each one spans.
        var count: Int {
            switch self {
            case .days: 14
            case .weeks: 12
            case .months: 12
            case .years: 5
            }
        }

        var component: Calendar.Component {
            switch self {
            case .days: .day
            case .weeks: .weekOfYear
            case .months: .month
            case .years: .year
            }
        }
    }

    struct Bucket: Identifiable, Sendable {
        var start: Date
        var label: String
        var seconds: Double
        var id: Date { start }
    }

    /// The chart's bars at a given scale, oldest first.
    static func buckets(_ scale: Scale, from summary: Summary, now: Date = .now) -> [Bucket] {
        let calendar = Calendar.current
        let anchor = startOfPeriod(scale, containing: now, calendar: calendar)

        return (0..<scale.count).reversed().compactMap { offset -> Bucket? in
            guard let start = calendar.date(byAdding: scale.component, value: -offset, to: anchor),
                  let end = calendar.date(byAdding: scale.component, value: 1, to: start) else { return nil }

            let seconds = summary.secondsByDay
                .filter { $0.key >= start && $0.key < end }
                .values
                .reduce(0, +)

            return Bucket(start: start, label: label(scale, for: start), seconds: seconds)
        }
    }

    private static func startOfPeriod(_ scale: Scale, containing date: Date, calendar: Calendar) -> Date {
        switch scale {
        case .days:
            return calendar.startOfDay(for: date)
        case .weeks:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        case .months:
            return calendar.dateInterval(of: .month, for: date)?.start ?? date
        case .years:
            return calendar.dateInterval(of: .year, for: date)?.start ?? date
        }
    }

    private static func label(_ scale: Scale, for start: Date) -> String {
        switch scale {
        case .days: start.formatted(.dateTime.weekday(.narrow))
        case .weeks: start.formatted(.dateTime.day())
        case .months: start.formatted(.dateTime.month(.narrow))
        case .years: start.formatted(.dateTime.year(.twoDigits))
        }
    }

    // MARK: - The line at the bottom

    /// Things that take a known amount of time.
    private static let yardsticks: [(name: String, seconds: Double)] = [
        // Sunlight crosses one astronomical unit in 499 seconds. (Light around
        // the Earth takes 0.13s and around the Sun 14s — both far too short to
        // measure an evening's listening against.)
        ("sunlight taking the trip to Earth", 499),
        // The Anglo-Zanzibar War, 27 August 1896: the shortest war on record.
        // Sources put it between 38 and 45 minutes; the lower figure is the one
        // usually given.
        ("the shortest war in history, twice over", 2 * 38 * 60),
        // Laws of the Game: two halves of forty-five minutes.
        ("a football match", 90 * 60),
        // The Norwegian working week is 37.5 hours over five days.
        ("a working day", 7.5 * 3_600),
        ("a full night's sleep", 8 * 3_600),
        // Scheduled block time, Oslo to New York, is a little over eight hours.
        ("the flight from Oslo to New York", 8 * 3_600),
        // 682 minutes for the three extended cuts, before the credits.
        ("the extended Lord of the Rings films", 11 * 3_600 + 22 * 60),
        // A solar day on Mars — a sol — is 24h 39m 35s.
        ("a day on Mars", 24 * 3_600 + 39 * 60 + 35),
        // NASA: Apollo 11 took 76 hours to cross the 240,000 miles to the Moon.
        ("Apollo 11's crossing to the Moon", 76 * 3_600),
        // Pogačar won the 2024 Tour de France in 83h 38m 56s of racing.
        ("riding the Tour de France", 83 * 3_600 + 38 * 60 + 56),
        // Hurtigruten's northbound sailing leaves Bergen at 20:30 and reaches
        // Kirkenes on the morning of the seventh day.
        ("the coastal voyage from Bergen to Kirkenes", 7 * 24 * 3_600),
        // 5 to 10 June 1967, and named for its length.
        ("the Six-Day War", 6 * 24 * 3_600)
    ]

    /// "About four times the flight to New York." Nil when there is not enough listening for any
    /// comparison to be worth making.
    static func comparison(for seconds: Double, on date: Date = .now) -> String? {
        guard seconds > 1_800 else { return nil }

        let viable = yardsticks.filter { yardstick in
            let times = seconds / yardstick.seconds
            return times >= 1 && times <= 40
        }
        guard !viable.isEmpty else {
            // Beyond every yardstick: say it against the longest rather than
            // saying nothing.
            guard let largest = yardsticks.max(by: { $0.seconds < $1.seconds }) else { return nil }
            return "About \(Int((seconds / largest.seconds).rounded())) times \(largest.name)."
        }

        let day = Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970 / 86_400)
        let choice = viable[abs(day &* 31) % viable.count]
        let times = Int((seconds / choice.seconds).rounded())

        return times <= 1
            ? "About as long as \(choice.name)."
            : "About \(times) times \(choice.name)."
    }

    /// "4h 20m", or "35m" when there are no hours to speak of.
    static func formatted(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }
}
