import Foundation
import SwiftData
import Testing

@testable import Eavesdrop

/// The rules a background wake reads.
@MainActor
struct BackgroundRulesTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    /// The trap, pinned.
    @Test("the fallback rules announce nothing, follow nothing and download nothing")
    func fallbackIsSilent() {
        let fallback = ResolvedSettings.fallback
        #expect(fallback.notifyNewEpisodes == false)
        #expect(fallback.followNewEpisodes == false)
        #expect(fallback.autoDownload == .stream)
    }

    /// And with settings to hand — which is what the background wake now supplies
    /// — the switch is what decides.
    @Test("given settings, the switch is what decides")
    func settingsDecide() throws {
        let context = try makeContext()

        let settings = AppSettings()
        settings.notifyNewEpisodes = true
        context.insert(settings)

        let podcast = Podcast(feedURL: "https://example.com/feed", title: "Show")
        context.insert(podcast)
        try context.save()

        #expect(podcast.settings(global: settings).notifyNewEpisodes)
    }

    /// A show that opts out on its own still opts out.
    @Test("a podcast's override beats the global switch")
    func overrideWins() throws {
        let context = try makeContext()

        let settings = AppSettings()
        settings.notifyNewEpisodes = true
        context.insert(settings)

        let podcast = Podcast(feedURL: "https://example.com/feed", title: "Show")
        podcast.overrideNotifyNewEpisodes = false
        context.insert(podcast)
        try context.save()

        #expect(podcast.settings(global: settings).notifyNewEpisodes == false)
    }

    // MARK: - Trim Silence is a switch

    /// It was Off / 1 / 2 / 3. It is a plain On / Off now, and the strengths that
    /// older builds stored are left in the synced records, unread.

    @Test("Trim Silence is off until it is switched on")
    func trimSilenceDefaultsOff() {
        #expect(ResolvedSettings.fallback.trimSilence == false)
        #expect(AppSettings().defaults.trimSilence == false)
    }

    @Test("the global switch decides, and a podcast's override beats it either way")
    func trimSilenceResolves() throws {
        let context = try makeContext()
        let settings = AppSettings()
        context.insert(settings)
        let podcast = Podcast(feedURL: "https://example.com/feed", title: "Show")
        context.insert(podcast)
        try context.save()

        // Following the global default, both ways.
        #expect(podcast.settings(global: settings).trimSilence == false)
        settings.trimSilence = true
        #expect(podcast.settings(global: settings).trimSilence)

        // Overriding it, both ways.
        podcast.overrideTrimSilence = false
        #expect(podcast.settings(global: settings).trimSilence == false)
        settings.trimSilence = false
        podcast.overrideTrimSilence = true
        #expect(podcast.settings(global: settings).trimSilence)

        // And handing it back.
        #expect(podcast.hasOverride(.trimSilence))
        podcast.clearOverride(.trimSilence)
        #expect(!podcast.hasOverride(.trimSilence))
        #expect(podcast.settings(global: settings).trimSilence == false)
    }

    @Test("a strength stored by an older build is ignored, whatever it was")
    func oldStrengthsAreIgnored() throws {
        let context = try makeContext()
        let settings = AppSettings()
        context.insert(settings)
        let podcast = Podcast(feedURL: "https://example.com/feed", title: "Show")
        context.insert(podcast)
        try context.save()

        // The switch is the whole answer. A level left beside it — including one
        // that was never a level — changes nothing and breaks nothing.
        for strength in [0, 1, 2, 3, 99, -4] {
            settings.trimSilence = true
            settings.trimSilenceStrength = strength
            #expect(settings.defaults.trimSilence, "strength \(strength) turned it off")
            settings.trimSilence = false
            #expect(!settings.defaults.trimSilence, "strength \(strength) turned it on")

            podcast.overrideTrimSilenceStrength = strength
            podcast.overrideTrimSilence = true
            #expect(podcast.settings(global: settings).trimSilence)
            podcast.overrideTrimSilence = false
            #expect(!podcast.settings(global: settings).trimSilence)
        }

        // An override that was never switched, with a strength left behind it, still
        // follows the global default.
        podcast.overrideTrimSilence = nil
        podcast.overrideTrimSilenceStrength = 3
        settings.trimSilence = true
        #expect(podcast.settings(global: settings).trimSilence)
    }

    @Test("writing the resolved defaults back reaches the stored switch")
    func trimSilenceWritesThrough() {
        let settings = AppSettings()
        var resolved = settings.defaults
        resolved.trimSilence = true
        settings.defaults = resolved
        #expect(settings.trimSilence)
        resolved.trimSilence = false
        settings.defaults = resolved
        #expect(!settings.trimSilence)
    }

    @Test("it reads as On or Off, and lays out as a switch")
    func trimSilenceReadsAsASwitch() {
        var resolved = ResolvedSettings.fallback
        #expect(resolved.displayValue(for: .trimSilence) == "Off")
        resolved.trimSilence = true
        #expect(resolved.displayValue(for: .trimSilence) == "On")
        #expect(SettingKey.trimSilence.layout == .toggle)
        #expect(!SettingKey.trimSilence.footnote.lowercased().contains("level"))
    }
}
