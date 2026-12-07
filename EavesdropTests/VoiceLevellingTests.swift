import Foundation
import Testing
@testable import Eavesdrop

/// The gain law behind voice levelling.
struct LevellerLawTests {
    private let law = LevellerLaw.two

    @Test("a passage already at the target is left alone")
    func targetIsUntouched() {
        #expect(law.correctionDB(forLevelDB: law.targetDB) == 0)
    }

    @Test("a quiet talker is lifted by the strength, not the whole difference")
    func liftsPartially() {
        // 12 dB below the target, at 0.7 strength: about 8.4 dB up, not 12.
        let correction = law.correctionDB(forLevelDB: law.targetDB - 12)
        #expect(abs(correction - 12 * law.strength) < 0.001)
        #expect(correction < 12, "correcting the whole difference is what sounds artificial")
    }

    @Test("a loud talker is held back by the same fraction")
    func cutsPartially() {
        let correction = law.correctionDB(forLevelDB: law.targetDB + 12)
        #expect(abs(correction + 12 * law.strength) < 0.001)
    }

    /// The cap is the difference between levelling and amplifying the room.
    @Test("the lift is capped")
    func capsBoost() {
        // Just above the floor, so it is not held: wants far more than the cap.
        let correction = law.correctionDB(forLevelDB: law.floorDB + 1)
        #expect(correction == law.maxBoostDB)
    }

    @Test("the cut is capped")
    func capsCut() {
        let correction = law.correctionDB(forLevelDB: 0)
        #expect(correction == -law.maxCutDB)
    }

    /// The failure this prevents: a pause between sentences reads as very quiet
    /// speech, gets lifted by everything available, and the room noise swells.
    @Test("silence asks for nothing rather than for everything")
    func floorHolds() {
        #expect(law.correctionDB(forLevelDB: law.floorDB - 1).isNaN)
        #expect(law.correctionDB(forLevelDB: -120).isNaN)
    }

    @Test("every level between the floor and full scale stays inside the caps")
    func staysWithinCaps() {
        for levelDB in stride(from: law.floorDB + 0.5, through: 0, by: 0.5) {
            let correction = law.correctionDB(forLevelDB: Float(levelDB))
            #expect(!correction.isNaN)
            #expect(correction <= law.maxBoostDB)
            #expect(correction >= -law.maxCutDB)
        }
    }
}

/// How the gain travels, a buffer at a time.
@Suite(.serialized)
struct LevellerMovementTests {
    private func start(_ law: LevellerLaw = .two) {
        Leveller.build(sampleRate: 44_100, framesPerBuffer: 1024)
        Leveller.adopt(law)
    }

    @Test("gain arrives at the correction without overshooting it")
    func converges() {
        start()
        let quiet = Leveller.law.targetDB - 12
        let wanted = Leveller.law.correctionDB(forLevelDB: quiet)

        var last = Leveller.appliedDB
        for _ in 0..<400 {
            let now = Leveller.advance(measuredDB: quiet)
            #expect(now >= last - 0.0001, "a rise must not stall or reverse")
            #expect(now <= wanted + 0.0001, "overshoot would be heard as a pump")
            last = now
        }
        #expect(abs(last - wanted) < 0.2, "should have arrived after a few seconds")
    }

    /// The asymmetry is the whole design: catching a shout late is worse than
    /// taking a moment to lift a murmur, and lifting fast is what pumps.
    @Test("gain comes down faster than it goes up")
    func fallsFasterThanItRises() {
        start()
        let quiet = Leveller.law.targetDB - 12
        for _ in 0..<10 { _ = Leveller.advance(measuredDB: quiet) }
        let rise = Leveller.appliedDB

        start()
        let loud = Leveller.law.targetDB + 12
        for _ in 0..<10 { _ = Leveller.advance(measuredDB: loud) }
        let fall = -Leveller.appliedDB

        #expect(fall > rise, "same distance, and the cut should have covered more of it")
    }

    @Test("a pause holds the gain instead of moving it")
    func silenceHolds() {
        start()
        let quiet = Leveller.law.targetDB - 12
        for _ in 0..<50 { _ = Leveller.advance(measuredDB: quiet) }
        let beforePause = Leveller.appliedDB
        #expect(beforePause > 0, "should have lifted something to hold")

        for _ in 0..<200 {
            #expect(Leveller.advance(measuredDB: -90) == beforePause)
        }
    }

    @Test("switching it on starts from unity rather than where it left off")
    func resetsToUnity() {
        start()
        for _ in 0..<50 { _ = Leveller.advance(measuredDB: Leveller.law.targetDB - 12) }
        #expect(Leveller.appliedDB > 0)

        Leveller.reset()
        #expect(Leveller.appliedDB == 0, "carrying a gain across a switch lands as a jump")
    }

    @Test("the ceiling leaves real headroom")
    func ceilingHasHeadroom() {
        #expect(Leveller.ceiling < 1, "a podcast that clips is worse than one that is uneven")
        #expect(Leveller.ceiling > 0.7, "and one throttled to nothing is no use either")
    }
}

/// The three levels, as a progression rather than three unrelated settings.
struct LevellerLevelTests {
    private let levels: [LevellerLaw] = [.one, .two, .three]

    @Test("each level corrects more of the difference than the one below")
    func strengthIncreases() {
        for (gentler, harder) in zip(levels, levels.dropFirst()) {
            #expect(harder.strength > gentler.strength)
        }
    }

    @Test("each level is allowed more lift and more cut than the one below")
    func rangeIncreases() {
        for (gentler, harder) in zip(levels, levels.dropFirst()) {
            #expect(harder.maxBoostDB > gentler.maxBoostDB)
            #expect(harder.maxCutDB > gentler.maxCutDB)
        }
    }

    @Test("each level moves faster than the one below")
    func speedIncreases() {
        for (gentler, harder) in zip(levels, levels.dropFirst()) {
            #expect(harder.riseSeconds < gentler.riseSeconds)
            #expect(harder.fallSeconds < gentler.fallSeconds)
        }
    }

    /// The asymmetry has to survive tuning: if a level is ever given a rise
    /// shorter than its fall it will pump, and no amount of listening to one
    /// passage will make that obvious.
    @Test("every level still comes down faster than it goes up")
    func everyLevelKeepsTheAsymmetry() {
        for law in levels {
            #expect(law.fallSeconds < law.riseSeconds, "level with strength \(law.strength)")
        }
    }

    @Test("the same talker is lifted more at each level")
    func liftsMoreAtEachLevel() {
        let quiet = LevellerLaw.two.targetDB - 14
        let corrections = levels.map { $0.correctionDB(forLevelDB: quiet) }
        #expect(corrections == corrections.sorted())
        #expect(Set(corrections).count == corrections.count, "the levels must be distinguishable")
    }

    @Test("off means no constants at all")
    func offHasNoLaw() {
        #expect(LevellerLaw.forLevel(.off) == nil)
        #expect(VoiceFilter.Curve.forLevel(.off) == nil)
    }
}

/// The three enhancement curves.
struct VoiceCurveTests {
    private let curves: [VoiceFilter.Curve] = [.one, .two, .three]

    /// Level 1 is what shipped in build 96. Somebody who has it on and likes it
    /// must hear exactly what they heard before, so these numbers are frozen.
    @Test("level 1 is unchanged from what shipped")
    func levelOneIsFrozen() {
        let one = VoiceFilter.Curve.one
        #expect(one.highPassHz == 80)
        #expect(one.presenceHz == 3000)
        #expect(one.presenceGainDB == 4)
        #expect(one.presenceQ == 0.9)
        #expect(one.mudGainDB == 0, "the low-mid dip is what levels 2 and 3 add")
    }

    @Test("each level cuts more rumble and lifts more presence")
    func progresses() {
        for (gentler, harder) in zip(curves, curves.dropFirst()) {
            #expect(harder.highPassHz >= gentler.highPassHz)
            #expect(harder.presenceGainDB > gentler.presenceGainDB)
        }
    }

    @Test("the low-mid move is always a cut, never a lift")
    func mudIsAlwaysACut() {
        for curve in curves {
            #expect(curve.mudGainDB <= 0, "lifting the mud is the opposite of the point")
        }
    }

    @Test("the high-pass stays under the lowest speech")
    func highPassStaysBelowSpeech() {
        for curve in curves {
            #expect(curve.highPassHz <= 120, "a bass voice reaches down near here")
        }
    }
}

/// That the leveller works in both directions, which the player's captions claim.
struct LevellerDirectionTests {
    @Test("every level lifts what is under the target", arguments: [LevellerLaw.one, .two, .three])
    func liftsQuiet(_ law: LevellerLaw) {
        #expect(law.correctionDB(forLevelDB: law.targetDB - 10) > 0)
    }

    @Test("every level holds back what is over it", arguments: [LevellerLaw.one, .two, .three])
    func cutsLoud(_ law: LevellerLaw) {
        #expect(law.correctionDB(forLevelDB: law.targetDB + 10) < 0)
    }

    /// A loud talker is already audible; a quiet one is the complaint. The cut
    /// being the smaller number is the design, not an oversight.
    @Test("every level is allowed to lift more than it cuts", arguments: [LevellerLaw.one, .two, .three])
    func liftsFurtherThanItCuts(_ law: LevellerLaw) {
        #expect(law.maxBoostDB > law.maxCutDB)
    }
}

/// The filter's shape, which is what the crackling turned out to be about.
@Suite(.serialized)
struct VoiceFilterStateTests {
    @Test("every level's filter is built once, ahead of the audio thread")
    func everyLevelIsPrepared() {
        VoiceFilter.build(sampleRate: 44_100, channels: 2)
        defer { VoiceFilter.destroy() }

        #expect(VoiceFilter.setup(for: .off) == nil, "off has no filter to apply")
        for level in AudioLevel.allCases where level.isOn {
            #expect(VoiceFilter.setup(for: level) != nil, "level \(level.label) was not prepared")
        }
    }

    /// The stereo bug: one run of filter memory shared by both channels meant each
    /// began from where the other left off, every buffer.
    @Test("each channel gets its own filter memory")
    func channelsDoNotShareState() {
        VoiceFilter.build(sampleRate: 44_100, channels: 2)
        defer { VoiceFilter.destroy() }

        let left = VoiceFilter.delay(forChannel: 0)
        let right = VoiceFilter.delay(forChannel: 1)
        #expect(left != nil)
        #expect(right != nil)
        #expect(left != right, "both channels were handed the same state")
    }

    @Test("a channel that does not exist is refused rather than aliased")
    func refusesChannelsBeyondTheFormat() {
        VoiceFilter.build(sampleRate: 44_100, channels: 1)
        defer { VoiceFilter.destroy() }

        #expect(VoiceFilter.delay(forChannel: 0) != nil)
        #expect(VoiceFilter.delay(forChannel: 1) == nil, "reading past the channel count must not wrap")
    }

    @Test("tearing down leaves nothing to read")
    func destroyClears() {
        VoiceFilter.build(sampleRate: 44_100, channels: 2)
        VoiceFilter.destroy()
        #expect(VoiceFilter.delay(forChannel: 0) == nil)
        #expect(VoiceFilter.setup(for: .one) == nil)
    }
}
