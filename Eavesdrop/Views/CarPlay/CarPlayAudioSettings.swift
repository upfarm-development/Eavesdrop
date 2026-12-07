import CarPlay
import UIKit

/// Speed, enhancement and levelling, as three rows you can change at the wheel.
@MainActor
enum CarPlayAudioSettings {
    /// The speeds worth having in a car — the phone's own presets, which are the ones already
    /// chosen as sensible, plus 2× because a car is where people reach for it.
    private static let speeds: [Double] = Tuning.speedPresets + [2.0]

    static func template() -> CPListTemplate {
        let speed = CPListItem(text: "Speed", detailText: nil)
        let enhancement = CPListItem(text: "Voice Enhancement", detailText: nil)
        let levelling = CPListItem(text: "Voice Levelling", detailText: nil)

        // Each handler advances its own setting, then rewrites its own subtitle.
        // `CPListItem` is a reference type and `setDetailText` updates the row in
        // place, so nothing has to be rebuilt or re-pushed to show the new value.
        speed.handler = { _, completion in
            PlayerEngine.shared.setRate(nextSpeed(after: PlayerEngine.shared.rate))
            speed.setDetailText(speedDetail())
            completion()
        }
        enhancement.handler = { _, completion in
            PlayerEngine.shared.setVoiceEnhancement(next(after: PlayerEngine.shared.voiceEnhancement))
            enhancement.setDetailText(enhancementDetail())
            completion()
        }
        levelling.handler = { _, completion in
            PlayerEngine.shared.setVoiceLevelling(next(after: PlayerEngine.shared.voiceLevelling))
            levelling.setDetailText(levellingDetail())
            completion()
        }

        speed.setDetailText(speedDetail())
        enhancement.setDetailText(enhancementDetail())
        levelling.setDetailText(levellingDetail())

        let template = CPListTemplate(title: "Audio", sections: [CPListSection(items: [speed, enhancement, levelling])])
        return template
    }

    // MARK: What each row says

    private static func speedDetail() -> String {
        Tuning.formatSpeed(PlayerEngine.shared.rate)
    }

    /// The level, and what it does, in the few words a glance affords.
    private static func enhancementDetail() -> String {
        switch PlayerEngine.shared.voiceEnhancement {
        case .off: "Off"
        case .one: "1 · cuts rumble, lifts speech"
        case .two: "2 · also thins the low mids"
        case .three: "3 · most, for a poor recording"
        }
    }

    private static func levellingDetail() -> String {
        guard let law = LevellerLaw.forLevel(PlayerEngine.shared.voiceLevelling) else { return "Off" }
        let percent = Int((law.strength * 100).rounded())
        return "\(PlayerEngine.shared.voiceLevelling.label) · evens out \(percent)% of the difference"
    }

    // MARK: Cycling

    /// Off, 1, 2, 3, and round again.
    private static func next(after level: AudioLevel) -> AudioLevel {
        let all = AudioLevel.allCases
        let index = all.firstIndex(of: level) ?? 0
        return all[(index + 1) % all.count]
    }

    /// The next preset above the current speed, wrapping at the top.
    static func nextSpeed(after rate: Double) -> Double {
        speeds.first { $0 > rate + 0.001 } ?? speeds[0]
    }
}
