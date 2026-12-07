import Foundation
import SwiftData

enum LibraryLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case list
    case grid
    /// Covers only — no titles, tighter spacing.
    case artwork

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .grid: "square.grid.2x2"
        case .artwork: "square.grid.3x3.fill"
        }
    }

    var label: String {
        switch self {
        case .list: "List"
        case .grid: "Grid"
        case .artwork: "Artwork only"
        }
    }

    var isGrid: Bool { self != .list }
    var showsLabels: Bool { self != .artwork }
}

/// The bands Home is built from, in the order they're drawn.
enum HomeSection: String, CaseIterable, Identifiable, Sendable {
    /// First by default — it is the answer to "what was I listening to?", which is
    /// the question most opens of the app are asking.
    case continueListening
    case pinned
    case folders
    case podcasts

    var id: String { rawValue }

    var label: String {
        switch self {
        case .continueListening: "Continue Listening"
        case .pinned: "Pinned"
        case .folders: "Folders"
        case .podcasts: "Podcasts"
        }
    }

    var symbol: String {
        switch self {
        case .continueListening: "play.circle.fill"
        case .pinned: "pin.fill"
        case .folders: "folder.fill"
        case .podcasts: "square.grid.2x2"
        }
    }
}

/// How the Now Playing screen is coloured.
enum NowPlayingTheme: String, CaseIterable, Identifiable, Sendable {
    /// Blurred artwork behind the controls — the default.
    case artwork
    /// Plain, following whatever the app's own light/dark setting resolves to.
    case theme

    /// Retired in favour of `theme`, which covers both. Kept only so stored
    /// values — including any already synced to another device through
    /// CloudKit — still decode instead of silently resetting to `artwork`.
    case light
    case dark

    var id: String { rawValue }

    /// The two a picker offers. `light` and `dark` are migrated on read rather
    /// than shown.
    static var selectable: [NowPlayingTheme] { [.artwork, .theme] }

    /// Kept short deliberately: the menu picker puts this on the same line as the
    /// row's own title, and a longer string wraps the row onto a second line —
    /// so the row changed height as you switched options.
    var label: String {
        switch self {
        case .artwork: "Artwork"
        case .theme, .light, .dark: "Theme"
        }
    }

    var symbol: String {
        switch self {
        case .artwork: "photo"
        case .theme, .light, .dark: "circle.lefthalf.filled"
        }
    }
}

/// The single global-defaults record. Every per-podcast setting falls back here.
@Model
final class AppSettings {
    /// There is only ever one row; the marker makes it findable. Uniqueness is
    /// enforced by `SyncCoordinator` rather than a constraint, which CloudKit bans.
    var marker: String = "global"

    var localSortRaw: String = LocalEpisodeSort.recentlyAdded.rawValue
    var feedSortRaw: String = EpisodeSort.newestFirst.rawValue
    /// Off by default: automatic refresh only covers shows you opt in, and a
    /// freshly added podcast shouldn't start filling your queue unasked.
    var followNewEpisodes: Bool = false
    var autoDownloadRaw: String = AutoDownloadPolicy.stream.rawValue
    var autoDeleteRaw: String = AutoDeletePolicy.never.rawValue
    var skipIntro: Int = 0
    var skipOutro: Int = 0
    var episodesToKeep: Int = 0
    var playbackSpeed: Double = 1.0
    /// Off by default: it is a correction, and most shows do not need correcting.
    // The Bool is the shipped field and stays one. Changing a stored property's
    // type is a destructive CloudKit change, and this one has been syncing since
    // build 96 — so "how hard" arrives beside "whether" rather than replacing it.
    var voiceEnhancement: Bool = false
    var voiceEnhancementStrength: Int = 1
    var voiceLevelling: Bool = false
    var voiceLevellingStrength: Int = 2
    /// Whether Trim Silence is on: a switch, and the only part of it that is read.
    var trimSilence: Bool = false
    /// Unused.
    var trimSilenceStrength: Int = 2
    /// Seconds of listening saved by trimming, for the whole library, ever.
    var secondsTrimmed: Double = 0

    var voiceEnhancementLevel: AudioLevel {
        get { voiceEnhancement ? AudioLevel(rawValue: voiceEnhancementStrength) ?? .one : .off }
        set {
            voiceEnhancement = newValue.isOn
            // Kept when switched off, so switching back on returns to the level
            // that was chosen rather than to level one.
            if newValue.isOn { voiceEnhancementStrength = newValue.rawValue }
        }
    }

    var voiceLevellingLevel: AudioLevel {
        get { voiceLevelling ? AudioLevel(rawValue: voiceLevellingStrength) ?? .two : .off }
        set {
            voiceLevelling = newValue.isOn
            if newValue.isOn { voiceLevellingStrength = newValue.rawValue }
        }
    }

    /// Off until asked for: notifications are a permission, not a default.
    var notifyNewEpisodes: Bool = false

    // MARK: App-wide behaviour (no per-podcast equivalent)
    var libraryLayoutRaw: String = LibraryLayout.artwork.rawValue
    /// Which grid style the list/grid toggle returns to, so switching to list and
    /// back doesn't silently drop you out of artwork-only.
    var lastGridLayoutRaw: String = LibraryLayout.artwork.rawValue
    /// Podcasts per row in the grid: 3 or 4.
    var gridColumnCount: Int = 3
    /// Unplayed-count badge on podcast artwork in the library.
    var showUnplayedBadge: Bool = true
    /// Open the full player when you start something. Off by default: starting an
    /// episode from a list usually means carrying on with the list.
    var openPlayerOnPlay: Bool = false
    /// Folder and playlist pages take their background colour from the covers inside them.
    var artworkTintedPages: Bool = true
    /// Drops the ambient mesh and the artwork wash for a flat background.
    var plainBackgrounds: Bool = true
    /// True black rather than near-black when dark.
    var trueBlackDark: Bool = false
    /// The accent that used to be choosable, per appearance.
    var accentLightRaw: String = "blue"
    var accentDarkRaw: String = "blue"
    /// Whether the player's transport and progress take the accent.
    var accentPlayerControls: Bool = false
    /// Whether trailers and promos are kept out of the automation.
    var filtersAnnouncements: Bool = false
    /// The Continue Listening row at the top of Home.
    var showContinueListening: Bool = true
    /// Folder names under their covers in the artwork-only layout. A folder there
    /// is a collage of four covers with no title, which tells you what is inside
    /// but not which folder it is — unlike a podcast, whose own artwork names it.
    var showFolderNamesInArtwork: Bool = true
    /// Rewind a few seconds when resuming, to re-establish context.
    var smartResumeEnabled: Bool = true
    var allowCellularDownloads: Bool = false
    var continuousPlayback: Bool = true
    var skipForwardInterval: Int = 30
    var skipBackInterval: Int = 15
    /// Fraction of an episode that must play before it counts as finished.
    var markPlayedThreshold: Double = 0.95
    /// Off by default: a full sweep on every launch is the most visible stutter the app has, and
    /// `BackgroundRefresh` already does the same work on a scheduled wake — measured at 6.4 seconds
    /// for a hundred feeds, on the efficiency cores, with…
    var refreshOnLaunch: Bool = false
    /// Ask how to handle a podcast right after adding it.
    var promptOnSubscribe: Bool = true
    var appearanceRaw: String = AppTheme.system.rawValue
    /// Order of the Home sections, as raw values separated by commas.
    var homeSectionOrderRaw: String = "pinned,folders,podcasts"
    var nowPlayingThemeRaw: String = NowPlayingTheme.theme.rawValue
    /// Show season tabs above the episode list where a feed carries seasons.
    var showSeasonTabs: Bool = false
    /// Keep the tab bar full size instead of letting it shrink on scroll — which
    /// also stops the player bar dropping down beside the shrunken tab bar.
    var pinPlayerBar: Bool = true

    /// Which round of default corrections this record has been through. Rows
    /// stored before the field existed fall back to 0 and get migrated; new
    /// records start current, because they're already built from today's defaults.
    var settingsRevision: Int = 0

    init() {
        self.marker = "global"
        self.settingsRevision = Self.currentRevision
    }

    var defaults: ResolvedSettings {
        get {
            ResolvedSettings(
                localSort: LocalEpisodeSort(rawValue: localSortRaw) ?? .recentlyAdded,
                feedSort: EpisodeSort(rawValue: feedSortRaw) ?? .newestFirst,
                followNewEpisodes: followNewEpisodes,
                autoDownload: AutoDownloadPolicy.resolve(autoDownloadRaw),
                autoDelete: AutoDeletePolicy(rawValue: autoDeleteRaw) ?? .never,
                // Clamped on read so a value stored under an older, wider range
                // can never resolve to something the controls can't represent.
                skipIntro: Tuning.clampSkip(skipIntro),
                skipOutro: Tuning.clampSkip(skipOutro),
                episodesToKeep: min(max(episodesToKeep, Tuning.keepRange.lowerBound), Tuning.keepRange.upperBound),
                playbackSpeed: Tuning.clampSpeed(playbackSpeed),
                voiceEnhancement: voiceEnhancementLevel,
                voiceLevelling: voiceLevellingLevel,
                trimSilence: trimSilence,
                notifyNewEpisodes: notifyNewEpisodes
            )
        }
        set {
            localSortRaw = newValue.localSort.rawValue
            feedSortRaw = newValue.feedSort.rawValue
            followNewEpisodes = newValue.followNewEpisodes
            autoDownloadRaw = newValue.autoDownload.rawValue
            autoDeleteRaw = newValue.autoDelete.rawValue
            skipIntro = newValue.skipIntro
            skipOutro = newValue.skipOutro
            episodesToKeep = newValue.episodesToKeep
            playbackSpeed = newValue.playbackSpeed
            voiceEnhancementLevel = newValue.voiceEnhancement
            voiceLevellingLevel = newValue.voiceLevelling
            trimSilence = newValue.trimSilence
            notifyNewEpisodes = newValue.notifyNewEpisodes
        }
    }

    /// Repaired on read, so an order stored before a section existed — or with a
    /// value removed — still yields every section exactly once.
    var homeSections: [HomeSection] {
        get {
            var seen: [HomeSection] = []
            for raw in homeSectionOrderRaw.split(separator: ",") {
                if let section = HomeSection(rawValue: String(raw)), !seen.contains(section) {
                    seen.append(section)
                }
            }
            // Placed where it belongs in the canonical order rather than at the end.
            for section in HomeSection.allCases where !seen.contains(section) {
                let rank = HomeSection.allCases.firstIndex(of: section) ?? 0
                let insertion = seen.firstIndex {
                    (HomeSection.allCases.firstIndex(of: $0) ?? 0) > rank
                } ?? seen.count
                seen.insert(section, at: insertion)
            }
            return seen
        }
        set { homeSectionOrderRaw = newValue.map(\.rawValue).joined(separator: ",") }
    }

    /// Always Theme.
    var nowPlayingTheme: NowPlayingTheme {
        get { .theme }
        set { nowPlayingThemeRaw = NowPlayingTheme.theme.rawValue }
    }

    var appearance: AppTheme {
        get { AppTheme(rawValue: appearanceRaw) ?? .system }
        set { appearanceRaw = newValue.rawValue }
    }

    var libraryLayout: LibraryLayout {
        get { LibraryLayout(rawValue: libraryLayoutRaw) ?? .grid }
        set {
            libraryLayoutRaw = newValue.rawValue
            // Remember the grid style so the toggle can come back to it.
            if newValue.isGrid { lastGridLayoutRaw = newValue.rawValue }
        }
    }

    /// The grid style to restore when toggling out of list view.
    var lastGridLayout: LibraryLayout {
        let stored = LibraryLayout(rawValue: lastGridLayoutRaw) ?? .grid
        return stored.isGrid ? stored : .grid
    }

    /// Fetch the global record, creating it on first launch.
    @MainActor
    static func current(in context: ModelContext) -> AppSettings {
        let descriptor = FetchDescriptor<AppSettings>(predicate: #Predicate { $0.marker == "global" })
        if let existing = try? context.fetch(descriptor).first {
            if existing.migrateDefaults() { try? context.save() }
            return existing
        }
        let created = AppSettings()
        context.insert(created)
        try? context.save()
        return created
    }

    // MARK: - Default corrections

    static let currentRevision = 4

    /// Brings a record stored under older defaults in line with the current ones,
    /// for values the user is unlikely to have chosen deliberately. Returns whether
    /// anything changed.
    @discardableResult
    private func migrateDefaults() -> Bool {
        guard settingsRevision < Self.currentRevision else { return false }

        if settingsRevision < 1 {
            // "Follow new episodes" used to default to on, so a library built before the change
            // carries that value whether or not it was ever a deliberate choice — and with it,
            // every podcast quietly feeding the queue.
            followNewEpisodes = false
        }

        if settingsRevision < 2 {
            // Covers only is the default now. Anyone who had deliberately chosen
            // it was already here; everyone else was on the labelled grid purely
            // because that used to be the default.
            libraryLayoutRaw = LibraryLayout.artwork.rawValue
            lastGridLayoutRaw = LibraryLayout.artwork.rawValue
        }

        if settingsRevision < 3 {
            // The player follows the app's own background now — the Soft Tint wash every other
            // screen sits on, which is what the concept draws.
            nowPlayingThemeRaw = NowPlayingTheme.theme.rawValue
        }

        if settingsRevision < 4 {
            // Flat backgrounds in both appearances.
            plainBackgrounds = true
        }

        settingsRevision = Self.currentRevision
        return true
    }
}
