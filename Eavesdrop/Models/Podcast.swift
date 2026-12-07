import Foundation
import SwiftData

@Model
final class Podcast {
    /// Normalised feed URL — the podcast's identity across refreshes and imports.
    /// Not a unique constraint: CloudKit doesn't support them, so identity is
    /// enforced by lookup before insert plus `SyncCoordinator`'s dedupe pass.
    var feedURL: String = ""

    var title: String = ""
    var author: String = ""
    var summary: String = ""
    var artworkURL: String?
    var websiteURL: String?
    var categories: [String] = []
    var language: String?

    /// `<itunes:type>` said "serial": the show is meant to be heard in order, so a season is one
    /// story rather than twelve unrelated ones.
    var isSerial: Bool = false

    var dateAdded: Date = Date()
    var lastRefreshed: Date?
    /// Publication date of the newest episode seen at the last refresh, used to
    /// decide which episodes count as "new" for follow / auto-download.
    var lastSeenEpisodeDate: Date?

    /// When something from this show was last played, and how far into the archive
    /// that episode was. Together they rank the Continue Listening section and
    /// locate the next episode in line, without reading any episode rows.
    var lastPlayedAt: Date?
    var lastPlayedPublishedAt: Date?

    /// Unused since the storage cap was removed and every episode is kept. Left in
    /// place deliberately: CloudKit can't drop a field from a published schema, so
    /// removing it would be a bigger change than it looks.
    var hasFullBackCatalogue: Bool = false

    var isPinned: Bool = false
    /// Manual position within the pinned strip, and within the library below it.
    var pinnedOrder: Int = 0
    var sortIndex: Int = 0

    @Relationship(deleteRule: .nullify, inverse: \Folder.storedPodcasts)
    var folder: Folder?

    // CloudKit refuses to mirror a store where any relationship is non-optional —
    // to-many included, which is easy to miss. The stored side is therefore
    // optional; callers keep using a plain array through the accessor below.
    @Relationship(deleteRule: .nullify, inverse: \Playlist.storedPodcasts)
    var storedPlaylists: [Playlist]?

    var playlists: [Playlist] {
        get { storedPlaylists ?? [] }
        set { storedPlaylists = newValue }
    }

    // MARK: Per-podcast overrides
    //
    // Each is nil when the podcast follows the global default. `ResolvedSettings`
    // layers whichever of these are set on top of `AppSettings`.

    var overrideLocalSort: String?
    var overrideFeedSort: String?
    var overrideFollowNewEpisodes: Bool?
    var overrideAutoDownload: String?
    var overrideAutoDelete: String?
    var overrideSkipIntro: Int?
    var overrideSkipOutro: Int?
    var overrideEpisodesToKeep: Int?
    var overridePlaybackSpeed: Double?
    var overrideVoiceEnhancement: Bool?
    var overrideVoiceEnhancementStrength: Int?
    var overrideVoiceLevelling: Bool?
    var overrideVoiceLevellingStrength: Int?
    var overrideTrimSilence: Bool?
    /// Unused, for the same reason as `AppSettings.trimSilenceStrength`: Trim
    /// Silence is a switch now, and dropping a synced property is a schema change
    /// for nothing. Whatever an older build left here is ignored.
    var overrideTrimSilenceStrength: Int?
    var overrideNotifyNewEpisodes: Bool?

    init(feedURL: String, title: String, author: String = "", summary: String = "") {
        self.feedURL = feedURL
        self.title = title
        self.author = author
        self.summary = summary
        self.dateAdded = .now
    }
}

// MARK: - Settings resolution

extension Podcast {
    /// Merge the global defaults with this podcast's overrides.
    func settings(global: AppSettings) -> ResolvedSettings {
        var resolved = global.defaults
        if let raw = overrideLocalSort, let value = LocalEpisodeSort(rawValue: raw) { resolved.localSort = value }
        if let raw = overrideFeedSort, let value = EpisodeSort(rawValue: raw) { resolved.feedSort = value }
        if let value = overrideFollowNewEpisodes { resolved.followNewEpisodes = value }
        if let raw = overrideAutoDownload { resolved.autoDownload = AutoDownloadPolicy.resolve(raw) }
        if let raw = overrideAutoDelete, let value = AutoDeletePolicy(rawValue: raw) { resolved.autoDelete = value }
        // Clamped for the same reason as the global defaults: overrides written
        // under an older, wider range must still land inside the current one.
        if let value = overrideSkipIntro { resolved.skipIntro = Tuning.clampSkip(value) }
        if let value = overrideSkipOutro { resolved.skipOutro = Tuning.clampSkip(value) }
        if let value = overrideEpisodesToKeep {
            resolved.episodesToKeep = min(max(value, Tuning.keepRange.lowerBound), Tuning.keepRange.upperBound)
        }
        if let value = overridePlaybackSpeed { resolved.playbackSpeed = Tuning.clampSpeed(value) }
        if let value = overrideVoiceEnhancement {
            resolved.voiceEnhancement = value
                ? AudioLevel(rawValue: overrideVoiceEnhancementStrength ?? 1) ?? .one
                : .off
        }
        if let value = overrideTrimSilence { resolved.trimSilence = value }
        if let value = overrideVoiceLevelling {
            resolved.voiceLevelling = value
                ? AudioLevel(rawValue: overrideVoiceLevellingStrength ?? 2) ?? .two
                : .off
        }
        if let value = overrideNotifyNewEpisodes { resolved.notifyNewEpisodes = value }
        return resolved
    }

    func hasOverride(_ key: SettingKey) -> Bool {
        switch key {
        case .localSort: overrideLocalSort != nil
        case .feedSort: overrideFeedSort != nil
        case .followNewEpisodes: overrideFollowNewEpisodes != nil
        case .autoDownload: overrideAutoDownload != nil
        case .autoDelete: overrideAutoDelete != nil
        case .voiceEnhancement: overrideVoiceEnhancement != nil
        case .voiceLevelling: overrideVoiceLevelling != nil
        case .trimSilence: overrideTrimSilence != nil
        case .notifyNewEpisodes: overrideNotifyNewEpisodes != nil
        case .skipIntro: overrideSkipIntro != nil
        case .skipOutro: overrideSkipOutro != nil
        case .episodesToKeep: overrideEpisodesToKeep != nil
        case .playbackSpeed: overridePlaybackSpeed != nil
        }
    }

    /// Hands one setting back to the global default.
    func clearOverride(_ key: SettingKey) {
        switch key {
        case .localSort: overrideLocalSort = nil
        case .feedSort: overrideFeedSort = nil
        case .followNewEpisodes: overrideFollowNewEpisodes = nil
        case .autoDownload: overrideAutoDownload = nil
        case .autoDelete: overrideAutoDelete = nil
        case .voiceEnhancement:
            overrideVoiceEnhancement = nil
            overrideVoiceEnhancementStrength = nil
        case .trimSilence: overrideTrimSilence = nil
        case .voiceLevelling:
            overrideVoiceLevelling = nil
            overrideVoiceLevellingStrength = nil
        case .notifyNewEpisodes: overrideNotifyNewEpisodes = nil
        case .skipIntro: overrideSkipIntro = nil
        case .skipOutro: overrideSkipOutro = nil
        case .episodesToKeep: overrideEpisodesToKeep = nil
        case .playbackSpeed: overridePlaybackSpeed = nil
        }
    }

    var overrideCount: Int {
        SettingKey.allCases.count(where: hasOverride)
    }
}

// MARK: - Derived values

extension Podcast {
    // Counts live in `LibraryMetrics`, which asks SQLite rather than materialising
    // every episode of every feed. Adding a convenience accessor back here would
    // quietly reintroduce that walk on any view that touches it.

    /// Recorded at refresh rather than derived, now that episodes live in another
    /// store and asking would mean a fetch per podcast.
    var latestEpisodeDate: Date? { lastSeenEpisodeDate }

    var artworkImageURL: URL? {
        artworkURL.flatMap(URL.init(string:))
    }

    var displayAuthor: String {
        author.isEmpty ? "Podcast" : author
    }
}
