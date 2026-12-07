import SwiftData
import SwiftUI

/// Read/write access to one setting at whichever level is being edited.
@MainActor
struct SettingsEditor {
    var global: AppSettings
    var podcast: Podcast?
    var save: () -> Void

    var isPodcastScope: Bool { podcast != nil }

    /// What is actually in force right now for this scope.
    var effective: ResolvedSettings {
        podcast?.settings(global: global) ?? global.defaults
    }

    func isOverridden(_ key: SettingKey) -> Bool {
        podcast?.hasOverride(key) ?? false
    }

    // MARK: - Per-setting bindings

    var localSort: Binding<LocalEpisodeSort> {
        binding(
            read: { $0.localSort },
            writeGlobal: { global.localSortRaw = $0.rawValue },
            writeOverride: { podcast?.overrideLocalSort = $0.rawValue }
        )
    }

    var feedSort: Binding<EpisodeSort> {
        binding(
            read: { $0.feedSort },
            writeGlobal: { global.feedSortRaw = $0.rawValue },
            writeOverride: { podcast?.overrideFeedSort = $0.rawValue }
        )
    }

    var followNewEpisodes: Binding<Bool> {
        binding(
            read: { $0.followNewEpisodes },
            writeGlobal: { global.followNewEpisodes = $0 },
            writeOverride: { podcast?.overrideFollowNewEpisodes = $0 }
        )
    }

    var autoDownload: Binding<AutoDownloadPolicy> {
        binding(
            read: { $0.autoDownload },
            writeGlobal: { global.autoDownloadRaw = $0.rawValue },
            writeOverride: { podcast?.overrideAutoDownload = $0.rawValue }
        )
    }

    var autoDelete: Binding<AutoDeletePolicy> {
        binding(
            read: { $0.autoDelete },
            writeGlobal: { global.autoDeleteRaw = $0.rawValue },
            writeOverride: { podcast?.overrideAutoDelete = $0.rawValue }
        )
    }

    var skipIntro: Binding<Int> {
        binding(
            read: { $0.skipIntro },
            writeGlobal: { global.skipIntro = Tuning.clampSkip($0) },
            writeOverride: { podcast?.overrideSkipIntro = Tuning.clampSkip($0) }
        )
    }

    var skipOutro: Binding<Int> {
        binding(
            read: { $0.skipOutro },
            writeGlobal: { global.skipOutro = Tuning.clampSkip($0) },
            writeOverride: { podcast?.overrideSkipOutro = Tuning.clampSkip($0) }
        )
    }

    var episodesToKeep: Binding<Int> {
        binding(
            read: { $0.episodesToKeep },
            writeGlobal: { global.episodesToKeep = $0 },
            writeOverride: { podcast?.overrideEpisodesToKeep = $0 }
        )
    }

    /// Asks for notification permission here rather than at the controls.
    var notifyNewEpisodes: Binding<Bool> {
        let base = binding(
            read: { $0.notifyNewEpisodes },
            writeGlobal: { global.notifyNewEpisodes = $0 },
            writeOverride: { podcast?.overrideNotifyNewEpisodes = $0 }
        )

        return Binding(
            get: { base.wrappedValue },
            set: { isOn in
                base.wrappedValue = isOn
                Task { @MainActor in
                    // Refused at the system level: the switch must not sit there
                    // claiming to be on while nothing can arrive.
                    if isOn, await NewEpisodeNotifier.requestAuthorization() == false {
                        base.wrappedValue = false
                    }
                    // After the permission answer rather than before it: a switch turned on and
                    // then refused should not leave a subscription waking the app for alerts it
                    // cannot post.
                    if let context = global.modelContext {
                        await NewEpisodePush.reconcile(context: context)
                    }
                }
            }
        )
    }

    /// The switch for whichever toggle-shaped setting is asked for.
    func toggle(for key: SettingKey) -> Binding<Bool> {
        switch key {
        case .followNewEpisodes: followNewEpisodes
        case .notifyNewEpisodes: notifyNewEpisodes
        case .trimSilence: trimSilence
        // Not toggle-shaped. Reached only if `SettingKey.layout` and this
        // disagree, and a switch bound to nothing is better than a switch bound
        // to the wrong setting.
        default: .constant(false)
        }
    }

    var voiceEnhancement: Binding<AudioLevel> {
        binding(
            read: { $0.voiceEnhancement },
            writeGlobal: { global.voiceEnhancementLevel = $0 },
            writeOverride: {
                podcast?.overrideVoiceEnhancement = $0.isOn
                if $0.isOn { podcast?.overrideVoiceEnhancementStrength = $0.rawValue }
            }
        )
    }

    var voiceLevelling: Binding<AudioLevel> {
        binding(
            read: { $0.voiceLevelling },
            writeGlobal: { global.voiceLevellingLevel = $0 },
            writeOverride: {
                podcast?.overrideVoiceLevelling = $0.isOn
                if $0.isOn { podcast?.overrideVoiceLevellingStrength = $0.rawValue }
            }
        )
    }

    var trimSilence: Binding<Bool> {
        binding(
            read: { $0.trimSilence },
            writeGlobal: { global.trimSilence = $0 },
            writeOverride: { podcast?.overrideTrimSilence = $0 }
        )
    }

    var playbackSpeed: Binding<Double> {
        binding(
            read: { $0.playbackSpeed },
            writeGlobal: { global.playbackSpeed = Tuning.clampSpeed($0) },
            writeOverride: { podcast?.overridePlaybackSpeed = Tuning.clampSpeed($0) }
        )
    }

    // MARK: - Plumbing

    private func binding<Value>(
        read: @escaping (ResolvedSettings) -> Value,
        writeGlobal: @escaping (Value) -> Void,
        writeOverride: @escaping (Value) -> Void
    ) -> Binding<Value> {
        Binding(
            get: { read(effective) },
            set: { newValue in
                if isPodcastScope {
                    // Touching a row is what pins it: from here on this podcast keeps
                    // its own value and stops tracking the global default.
                    writeOverride(newValue)
                } else {
                    writeGlobal(newValue)
                }
                save()
                // The record is not what the player reads. It resolved its rules
                // when the episode started, so without this a setting changed
                // mid-listen applied to the next episode instead of this one.
                PlayerEngine.shared.refreshEffectiveSettings()
            }
        )
    }

    /// Drops every override so the podcast follows the global defaults again.
    func resetAllOverrides() {
        guard let podcast else { return }
        for key in SettingKey.allCases {
            podcast.clearOverride(key)
        }
        save()
        PlayerEngine.shared.refreshEffectiveSettings()
    }
}
