import Foundation
import SwiftData

enum DownloadStatus: String, Codable, Sendable {
    case none
    case queued
    case downloading
    case downloaded
    case failed
    /// Stopped by somebody, on purpose. Never counted as stalled: nothing is
    /// wrong, and a download that was put down by hand is not for the library
    /// to quietly tidy away.
    case paused

    /// The states that mean a download was wanted and has not arrived. Whether
    /// one is *stalled* rather than merely in progress is the download
    /// manager's to say.
    static let stalledCandidates: [DownloadStatus] = [.queued, .downloading, .failed]
}

@Model
final class Episode {
    /// The columns the app actually asks questions about.
    #Index<Episode>(
        [\.id],
        [\.downloadStatusRaw],
        [\.isInQueue],
        [\.isPlayed],
        [\.addedAt],
        [\.publishedAt]
    )

    /// Feed GUIDs are only unique within a feed, so identity is feed + guid.
    /// Not a unique constraint — see `Podcast.feedURL`.
    var id: String = ""

    var guid: String = ""
    var title: String = ""
    var summary: String = ""
    var publishedAt: Date = Date.distantPast
    /// Seconds. Zero when the feed omits a duration and nothing has played yet.
    var duration: Double = 0
    var audioURL: String = ""
    var artworkURL: String?
    var seasonNumber: Int?
    /// Points at a separate Podcasting 2.0 chapters document, when the feed has one.
    var chaptersURL: String?
    /// Podcasting 2.0 `<podcast:transcript>`: where the words are, and how to
    /// read the document they are in. Local-only like the rest of an episode —
    /// the feed is the source of truth and this is fetched again with it.
    var transcriptURL: String?
    var transcriptType: String?
    var episodeNumber: Int?
    var isExplicit: Bool = false

    // MARK: The show, copied rather than related
    //
    // Episodes live in a local store and podcasts in the synced one, and SwiftData
    // relationships cannot cross between the two. Copying the three things a row
    // actually displays is cheaper than looking the show up for every row, and the
    // episode store is local, so writing them costs nothing anybody pays for.
    //
    // The trade-off is staleness: a show that renames itself carries its old name
    // on existing episodes until the next refresh rewrites them.
    var podcastTitle: String = ""
    var podcastAuthor: String = ""
    var podcastArtworkURL: String?

    // MARK: Playback state
    var playbackPosition: Double = 0
    /// Whether the episode landed on the shelf because it was downloaded, rather
    /// than because it was added deliberately. Deleting the file clears the former
    /// and leaves the latter alone.
    var addedByDownload: Bool = false
    /// Whether it landed on the shelf only because it was played, rather than because it was added.
    var addedByPlay: Bool = false
    /// Whether the app lined it up in Up Next (the rest of a show, a playlist's remainder) rather
    /// than the listener choosing it.
    var queuedAutomatically: Bool = false
    /// Whether the show's auto-download rule has already been applied to this
    /// episode. The catch-up pass looks only at episodes it has not, so an
    /// episode the listener deleted on purpose is not fetched again.
    var autoDownloadAttempted: Bool = false

    var isPlayed: Bool = false
    var playedAt: Date?
    var lastPlayedAt: Date?

    // MARK: Shelf state
    /// Set when the episode is downloaded or explicitly added to Up Next — this is
    /// what "downloaded / added episodes" sorting works over.
    var addedAt: Date?
    var isInQueue: Bool = false
    /// Waved away on the Latest screen. Distinct from played, and deliberately
    /// not implied by queueing: an episode you have lined up is one you still
    /// mean to hear, so it stays listed until it has actually been played.
    var dismissedAt: Date?
    /// Position in the play queue.
    var queueOrder: Int = 0

    // MARK: Download state
    var downloadStatusRaw: String = DownloadStatus.none.rawValue
    /// Relative to the app's Documents directory; the container path changes between
    /// launches on device, so an absolute URL cannot be persisted.
    var localFileName: String?
    var downloadedAt: Date?
    var fileSize: Int64 = 0

    init(guid: String, feedURL: String, title: String, audioURL: String, publishedAt: Date) {
        self.id = Episode.identity(feedURL: feedURL, guid: guid)
        self.guid = guid
        self.title = title
        self.audioURL = audioURL
        self.publishedAt = publishedAt
    }

    /// The feed this belongs to, read back out of the identity rather than stored.
    var feedURL: String {
        String(id.prefix { $0 != Self.identitySeparator })
    }

    private static let identitySeparator: Character = "\u{1}"

    static func identity(feedURL: String, guid: String) -> String {
        "\(feedURL)\(identitySeparator)\(guid)"
    }

    /// Half-open bounds covering every episode of one feed, for predicates.
    static func identityRange(feedURL: String) -> (lower: String, upper: String) {
        let separator = identitySeparator.unicodeScalars.first!.value
        let next = Unicode.Scalar(separator + 1)!
        return ("\(feedURL)\(identitySeparator)", "\(feedURL)\(Character(next))")
    }
}

// MARK: - Derived values

extension Episode {
    var downloadStatus: DownloadStatus {
        get { DownloadStatus(rawValue: downloadStatusRaw) ?? .none }
        set { downloadStatusRaw = newValue.rawValue }
    }

    var isDownloaded: Bool { downloadStatus == .downloaded }

    /// Where the audio actually is: the local copy when downloaded, otherwise the stream.
    var localFileURL: URL? {
        guard let localFileName else { return nil }
        let url = FileStore.downloadsDirectory.appendingPathComponent(localFileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var playbackURL: URL? {
        // `secured` only touches http, so a local file:// URL passes through.
        localFileURL ?? URL(string: audioURL)?.secured
    }

    var isStreaming: Bool { localFileURL == nil }

    var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(playbackPosition / duration, 0), 1)
    }

    var hasStarted: Bool { playbackPosition > 5 && !isPlayed }

    var remainingSeconds: Double {
        max(duration - playbackPosition, 0)
    }

    var displayArtworkURL: URL? {
        if let artworkURL, let url = URL(string: artworkURL) { return url }
        return podcastArtworkURL.flatMap { URL(string: $0) }
    }

    /// The date auto-delete counts from, depending on the policy in force.
    func deletionAnchor(for policy: AutoDeletePolicy) -> Date? {
        policy.countsFromDownload ? downloadedAt : playedAt
    }

    /// On the shelf that "Downloaded & Added" lists.
    var isAdded: Bool { addedAt != nil }

    /// On the shelf: something you chose to keep, rather than just a feed entry.
    var isOnShelf: Bool { isDownloaded || isAdded || isInQueue }

    /// Anything the listener has touched. Pruning must never remove these.
    var hasListeningState: Bool {
        isPlayed || isOnShelf || playbackPosition > 0
    }

    func setAdded(_ added: Bool) {
        // Either way this is the listener deciding, so the app no longer gets to
        // take it back.
        addedByPlay = false
        if added {
            if addedAt == nil { addedAt = .now }
            queuedAutomatically = false
        } else {
            addedAt = nil
            isInQueue = false
            queuedAutomatically = false
        }
    }

    func markPlayed(_ played: Bool) {
        isPlayed = played
        playedAt = played ? .now : nil
        if played {
            playbackPosition = duration
        } else if playbackPosition >= duration {
            playbackPosition = 0
        }
    }
}

// MARK: - Formatting

extension Episode {
    var durationText: String {
        Self.durationFormatter(duration)
    }

    var remainingText: String {
        if isPlayed { return "Played" }
        if hasStarted { return "\(Self.durationFormatter(remainingSeconds)) left" }
        return Self.durationFormatter(duration)
    }

    static func durationFormatter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return "\(hours) hr \(minutes) min"
        }
        if minutes > 0 {
            return "\(minutes) min"
        }
        return "\(total) sec"
    }

    static func clockFormatter(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    var publishedText: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(publishedAt) { return "Today" }
        if calendar.isDateInYesterday(publishedAt) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: publishedAt, to: .now).day ?? 0
        if days < 7 { return publishedAt.formatted(.dateTime.weekday(.wide)) }
        if calendar.isDate(publishedAt, equalTo: .now, toGranularity: .year) {
            return publishedAt.formatted(.dateTime.month(.abbreviated).day())
        }
        return publishedAt.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

// MARK: - Sorting

extension Array where Element == Episode {
    func sorted(by order: EpisodeSort) -> [Episode] {
        switch order {
        case .newestFirst: sorted { $0.publishedAt > $1.publishedAt }
        case .oldestFirst: sorted { $0.publishedAt < $1.publishedAt }
        case .titleAscending: sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .titleDescending: sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
        case .shortestFirst: sorted { $0.duration < $1.duration }
        case .longestFirst: sorted { $0.duration > $1.duration }
        }
    }

    func sorted(by order: LocalEpisodeSort) -> [Episode] {
        switch order {
        case .newestFirst: sorted { $0.publishedAt > $1.publishedAt }
        case .oldestFirst: sorted { $0.publishedAt < $1.publishedAt }
        case .recentlyAdded: sorted { ($0.addedAt ?? $0.publishedAt) > ($1.addedAt ?? $1.publishedAt) }
        case .oldestAdded: sorted { ($0.addedAt ?? $0.publishedAt) < ($1.addedAt ?? $1.publishedAt) }
        case .titleAscending: sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .shortestFirst: sorted { $0.duration < $1.duration }
        case .longestFirst: sorted { $0.duration > $1.duration }
        }
    }
}
