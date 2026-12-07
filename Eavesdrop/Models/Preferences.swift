import Foundation

// MARK: - Sorting

enum EpisodeSort: String, Codable, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst
    case titleAscending
    case titleDescending
    case shortestFirst
    case longestFirst

    var id: String { rawValue }

    var label: String {
        switch self {
        case .newestFirst: "Newest first"
        case .oldestFirst: "Oldest first"
        case .titleAscending: "Title A–Z"
        case .titleDescending: "Title Z–A"
        case .shortestFirst: "Shortest first"
        case .longestFirst: "Longest first"
        }
    }

    var symbol: String {
        switch self {
        case .newestFirst, .oldestFirst: "calendar"
        case .titleAscending, .titleDescending: "textformat"
        case .shortestFirst, .longestFirst: "clock"
        }
    }
}

/// Sort applied to the local shelf — episodes that are downloaded or were added to the queue.
enum LocalEpisodeSort: String, Codable, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst
    case recentlyAdded
    case oldestAdded
    case titleAscending
    case shortestFirst
    case longestFirst

    var id: String { rawValue }

    var label: String {
        switch self {
        case .newestFirst: "Newest published"
        case .oldestFirst: "Oldest published"
        case .recentlyAdded: "Recently added"
        case .oldestAdded: "Oldest added"
        case .titleAscending: "Title A–Z"
        case .shortestFirst: "Shortest first"
        case .longestFirst: "Longest first"
        }
    }
}

// MARK: - Automation policies

/// Whether new episodes are kept on device or played over the network.
enum AutoDownloadPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case stream
    case download

    var id: String { rawValue }

    var label: String {
        switch self {
        case .stream: "Stream"
        case .download: "Download"
        }
    }

    var detail: String {
        switch self {
        case .stream: "New episodes stay online and stream when you play them."
        case .download: "New episodes download automatically, up to the number of episodes you keep."
        }
    }

    /// Accepts the pre-rework raw values so existing libraries keep working.
    static func resolve(_ raw: String) -> AutoDownloadPolicy {
        if let value = AutoDownloadPolicy(rawValue: raw) { return value }
        switch raw {
        case "latestEpisode", "allNewEpisodes": return .download
        default: return .stream
        }
    }
}

enum AutoDeletePolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case never
    case whenPlayed
    case oneDayAfterPlaying
    case sevenDaysAfterPlaying
    case thirtyDaysAfterDownload

    var id: String { rawValue }

    var label: String {
        switch self {
        case .never: "Never"
        case .whenPlayed: "As soon as played"
        case .oneDayAfterPlaying: "1 day after playing"
        case .sevenDaysAfterPlaying: "7 days after playing"
        case .thirtyDaysAfterDownload: "30 days after download"
        }
    }

    /// Grace period between the trigger event and deletion.
    var grace: TimeInterval? {
        switch self {
        case .never: nil
        case .whenPlayed: 0
        case .oneDayAfterPlaying: 86_400
        case .sevenDaysAfterPlaying: 7 * 86_400
        case .thirtyDaysAfterDownload: 30 * 86_400
        }
    }

    /// Whether the countdown starts at download time rather than at play time.
    var countsFromDownload: Bool { self == .thirtyDaysAfterDownload }
}

/// Follow the system, or pin the app to one appearance.
enum AppTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

// MARK: - Sleep timer

enum SleepTimer: Equatable, Hashable, Identifiable, Sendable {
    case minutes(Int)
    case endOfEpisode

    var id: String {
        switch self {
        case .minutes(let count): "m\(count)"
        case .endOfEpisode: "end"
        }
    }

    var label: String {
        switch self {
        case .minutes(let count): count >= 60 ? "\(count / 60) hour" : "\(count) minutes"
        case .endOfEpisode: "End of episode"
        }
    }

    var shortLabel: String {
        switch self {
        case .minutes(let count): "\(count)m"
        case .endOfEpisode: "End"
        }
    }
}

// MARK: - Tunable ranges

enum Tuning {
    /// Intro/outro skip is adjusted in 5 second steps, per the app's design.
    static let skipStep: Int = 5
    static let skipRange: ClosedRange<Int> = 0...600

    /// Playback speed is adjusted in 0.05x increments.
    /// Twentieths. One-hundredths meant a dozen taps to move from 1.0 to 1.15, and
    /// nobody can hear the difference between 1.12 and 1.13.
    static let speedStep: Double = 0.05
    static let speedRange: ClosedRange<Double> = 0.5...3.0

    /// One-tap speeds, weighted towards the slow end where small steps matter most.
    static let speedPresets: [Double] = [0.8, 1.0, 1.1, 1.2, 1.5, 1.75]

    /// 0 means "keep everything".
    static let keepRange: ClosedRange<Int> = 0...100

    static func clampSkip(_ value: Int) -> Int {
        let stepped = (Double(value) / Double(skipStep)).rounded() * Double(skipStep)
        return min(max(Int(stepped), skipRange.lowerBound), skipRange.upperBound)
    }

    /// Time saved, said the way a person would say it.
    static func formatSaved(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total)s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? "\(hours) hr" : "\(hours) hr \(remainder) min"
    }

    static func clampSpeed(_ value: Double) -> Double {
        let stepped = (value / speedStep).rounded() * speedStep
        return min(max(stepped, speedRange.lowerBound), speedRange.upperBound)
    }

    /// Trailing zeros trimmed: "1×", "1.1×", "1.25×" rather than "1.00×", "1.10×".
    static func formatSpeed(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        let text = rounded == rounded.rounded()
            ? String(format: "%.0f", rounded)
            : String(format: "%g", rounded)
        return "\(text)×"
    }

    /// Seconds up to a minute, minutes and seconds past it. "70s" is a number
    /// you have to do arithmetic on before you know what it means; "1m 10s" is
    /// already the answer. Whole minutes drop the remainder — "2m", not "2m 0s".
    static func formatSkip(_ seconds: Int) -> String {
        guard seconds > 0 else { return "Off" }
        guard seconds >= 60 else { return "\(seconds)s" }
        let minutes = seconds / 60
        let remainder = seconds % 60
        return remainder == 0 ? "\(minutes)m" : "\(minutes)m \(remainder)s"
    }

    static func formatKeep(_ count: Int) -> String {
        count == 0 ? "All episodes" : "\(count) episode\(count == 1 ? "" : "s")"
    }
}

// MARK: - Resolved settings

/// The fully-resolved set of behaviours for one podcast: global defaults with the
/// podcast's own overrides layered on top. Every screen reads this rather than
/// reaching into either source directly.
struct ResolvedSettings: Equatable, Sendable {
    var localSort: LocalEpisodeSort
    var feedSort: EpisodeSort
    var followNewEpisodes: Bool
    var autoDownload: AutoDownloadPolicy
    var autoDelete: AutoDeletePolicy
    var skipIntro: Int
    var skipOutro: Int
    var episodesToKeep: Int
    var playbackSpeed: Double
    var voiceEnhancement: AudioLevel
    var voiceLevelling: AudioLevel
    var trimSilence: Bool
    var notifyNewEpisodes: Bool

    /// Short human-readable value for one setting, used in summary rows.
    func displayValue(for key: SettingKey) -> String {
        switch key {
        case .localSort: localSort.label
        case .feedSort: feedSort.label
        case .followNewEpisodes: followNewEpisodes ? "On" : "Off"
        case .autoDownload: autoDownload.label
        case .autoDelete: autoDelete.label
        case .skipIntro: Tuning.formatSkip(skipIntro)
        case .skipOutro: Tuning.formatSkip(skipOutro)
        case .episodesToKeep: Tuning.formatKeep(episodesToKeep)
        case .playbackSpeed: Tuning.formatSpeed(playbackSpeed)
        case .voiceEnhancement: voiceEnhancement.isOn ? "Level \(voiceEnhancement.label)" : "Off"
        case .voiceLevelling: voiceLevelling.isOn ? "Level \(voiceLevelling.label)" : "Off"
        case .trimSilence: trimSilence ? "On" : "Off"
        case .notifyNewEpisodes: notifyNewEpisodes ? "On" : "Off"
        }
    }

    static let fallback = ResolvedSettings(
        localSort: .recentlyAdded,
        feedSort: .newestFirst,
        followNewEpisodes: false,
        autoDownload: .stream,
        autoDelete: .never,
        skipIntro: 0,
        skipOutro: 0,
        episodesToKeep: 0,
        playbackSpeed: 1.0,
        voiceEnhancement: .off,
        voiceLevelling: .off,
        trimSilence: false,
        notifyNewEpisodes: false
    )
}

/// Identifies one tunable setting so a single row view can drive both the global
/// screen and the per-podcast screen (where it also carries an override toggle).
enum SettingKey: String, CaseIterable, Identifiable, Sendable {
    case localSort
    case feedSort
    case followNewEpisodes
    case autoDownload
    case autoDelete
    case skipIntro
    case skipOutro
    case episodesToKeep
    case playbackSpeed
    case voiceEnhancement
    case voiceLevelling
    case trimSilence
    case notifyNewEpisodes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .localSort: "Yours"
        case .feedSort: "All episodes"
        case .followNewEpisodes: "Follow new episodes"
        case .autoDownload: "Auto download"
        case .autoDelete: "Auto delete"
        case .skipIntro: "Skip intro"
        case .skipOutro: "Skip outro"
        case .episodesToKeep: "Episodes to keep"
        case .playbackSpeed: "Playback speed"
        case .voiceEnhancement: "Voice enhancement"
        case .voiceLevelling: "Voice levelling"
        case .trimSilence: "Trim silence"
        case .notifyNewEpisodes: "New episode alerts"
        }
    }

    /// Used when several settings share one screen and the section already gives
    /// the context.
    var shortTitle: String {
        switch self {
        case .skipIntro: "Intro"
        case .skipOutro: "Outro"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .localSort: "arrow.up.arrow.down.square"
        case .feedSort: "list.bullet.indent"
        case .followNewEpisodes: "bell.badge"
        case .autoDownload: "arrow.down.circle"
        case .autoDelete: "trash.circle"
        case .skipIntro: "forward.end.alt"
        case .skipOutro: "backward.end.alt"
        case .episodesToKeep: "tray.full"
        case .playbackSpeed: "speedometer"
        case .voiceEnhancement: "waveform"
        case .voiceLevelling: "speaker.wave.2"
        case .trimSilence: "waveform.path"
        case .notifyNewEpisodes: "bell.badge"
        }
    }

    /// How the row presents itself: control beside the label, control underneath,
    /// or a switch that owns the label.
    enum Layout {
        case inline
        case stacked
        case toggle
    }

    var layout: Layout {
        switch self {
        case .localSort, .feedSort, .autoDelete: .inline
        case .followNewEpisodes, .notifyNewEpisodes, .trimSilence: .toggle
        case .voiceEnhancement, .voiceLevelling: .inline
        case .autoDownload, .skipIntro, .skipOutro, .episodesToKeep, .playbackSpeed: .stacked
        }
    }

    var footnote: String {
        switch self {
        case .localSort: "Order of the episodes on Yours."
        case .feedSort: "Order of every episode available in the feed."
        case .followNewEpisodes: "Show this podcast's new episodes in Latest. Nothing is queued — Up Next is what you play and add."
        case .autoDownload: "Download new episodes without asking."
        case .autoDelete: "Remove downloads once you are done with them."
        case .skipIntro: "Jump forward this far when an episode starts."
        case .skipOutro: "Finish this far before the end of an episode."
        case .episodesToKeep: "Delete the oldest downloads beyond this many."
        case .playbackSpeed: "Adjustable in 0.05× increments."
        case .voiceEnhancement: "Cuts rumble below 80 Hz and lifts the range consonants sit in, so a quiet or distant speaker is easier to follow. Gentle by design — a well-produced show should sound much the same."
        case .voiceLevelling: "Brings quiet or distant speakers up and loud ones down as the episode plays, so two people in the same conversation sit at the same volume. It levels within an episode, not between them, and it leaves the pauses alone rather than swelling the room noise in them."
        case .trimSilence: "Shortens the pauses between sentences so an episode takes less time to hear. Speech is never touched, and chapters, bookmarks and the transcript stay where they were. Works on downloaded episodes."
        case .notifyNewEpisodes: "Notify when this show publishes. The app is nudged to go and look shortly after shows publish, so alerts usually arrive within the half hour rather than whenever iOS next gets round to checking. Still needs Background App Refresh switched on, and iOS limits how often any app can be woken this way."
        }
    }
}
