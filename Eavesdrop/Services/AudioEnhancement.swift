import Accelerate
import AVFoundation
import Foundation
import MediaToolbox
import Synchronization

/// How hard either voice treatment works, off through three.
enum AudioLevel: Int, Codable, CaseIterable, Identifiable, Sendable {
    case off = 0
    case one = 1
    case two = 2
    case three = 3

    var id: Int { rawValue }

    var isOn: Bool { self != .off }

    /// Short enough for a segmented control.
    var label: String {
        switch self {
        case .off: "Off"
        case .one: "1"
        case .two: "2"
        case .three: "3"
        }
    }
}

/// The audio processing hook: the voice curve and the leveller, on a tap attached to whatever is
/// playing.
enum AudioEnhancement {
    /// Whether the filters are applied to what is playing.
    static let isEnabled = Atomic<Bool>(false)

    /// Whether the processing format is the 32-bit float the DSP below assumes.
    /// Read on the audio thread, so it is set once in `prepare` rather than
    /// inspected per buffer.
    static let formatIsFloat = Atomic<Bool>(false)

    /// Whether the leveller is evening out the voices in what is playing.
    static let isLevelling = Atomic<Bool>(false)

    /// Which curve the filters are using, as a raw value the audio thread can read.
    static let enhancementLevel = Atomic<Int>(0)
    /// Which set of leveller constants is in force.
    static let levellingLevel = Atomic<Int>(0)

    /// Turning the filters on and off, so callers need nothing from
    /// `Synchronization` to do it.
    static func setEnhancement(_ level: AudioLevel) {
        // Just the two atomics. Every level's filter is built when the format is
        // known, so choosing one is a pointer read on the audio thread rather than
        // a rebuild between two buffers of sound.
        enhancementLevel.store(level.rawValue, ordering: .relaxed)
        isEnabled.store(level.isOn, ordering: .relaxed)
    }

    static func setLevelling(_ level: AudioLevel) {
        // Switched on mid-episode, the leveller must not carry the gain it had settled on last time
        // — that lands as a jump.
        if levellingLevel.load(ordering: .relaxed) != level.rawValue { Leveller.reset() }
        levellingLevel.store(level.rawValue, ordering: .relaxed)
        isLevelling.store(level.isOn, ordering: .relaxed)
    }

    /// Cleared when a new item starts, so a format that never arrives cannot leave
    /// the previous episode's answer standing.
    static func resetFormat() {
        formatIsFloat.store(false, ordering: .relaxed)
    }

    /// Whether this episode's audio can be treated at all, and why not when it cannot.
    enum Availability: Equatable, Sendable {
        case available
        /// No audio track to attach a mix to. An HLS stream exposes none, which is
        /// how a show delivered that way presents itself.
        case liveStream
        /// The tracks could not be read, or the tap could not be made. Rare, and
        /// distinct from the above because it is not a property of the show.
        case unavailable
    }

    struct Mix: Sendable {
        var availability: Availability
        var mix: AVAudioMix?
    }

    /// Builds the mix for an item, or says why it cannot.
    @MainActor
    static func makeMix(for asset: AVAsset, splices: [Double] = []) async -> Mix {
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            log("could not load tracks — \(error.localizedDescription)")
            return Mix(availability: .unavailable, mix: nil)
        }

        guard let track = tracks.first else {
            // The HLS case, and the answer to question 2 for this episode.
            log("no audio track on this asset, no mix attached")
            return Mix(availability: .liveStream, mix: nil)
        }

        let parameters = AVMutableAudioMixInputParameters(track: track)
        var availability = Availability.available
        if let tap = makeTap() {
            parameters.audioTapProcessor = tap
        } else {
            log("MTAudioProcessingTapCreate failed")
            availability = .unavailable
            // Nothing to put the voice treatments on, but a trimmed item still
            // wants its splices smoothed.
            if splices.isEmpty { return Mix(availability: .unavailable, mix: nil) }
        }
        TrimmedItemBuilder.addSpliceRamps(to: parameters, at: splices)

        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return Mix(availability: availability, mix: mix)
    }

    /// Diagnostics is compiled out of release builds, so every call goes through
    /// here rather than being wrapped at each site.
    @MainActor
    static func log(_ message: String) {
#if DEBUG || PERF_LOGGING
        Diagnostics.log("audio tap: \(message)")
#endif
    }

    /// What the audio is going out through, which is the whole question for
    /// AirPlay. Named the way the route reports itself.
    static var routeDescription: String {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .map { "\($0.portType.rawValue)" }
            .joined(separator: "+")
    }

    private static func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: nil,
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: tapUnprepare,
            process: tapProcess
        )

        var tap: MTAudioProcessingTap?
        // Pre-effects, not post.
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PreEffects,
            &tap
        )
        return status == noErr ? tap : nil
    }
}

// MARK: - Filters

/// The voice curve: a high-pass and a presence lift, as two biquad sections.
enum VoiceFilter {
    /// One curve, as the three moves that make speech clearer.
    struct Curve: Sendable {
        var highPassHz: Double
        var mudHz: Double
        var mudGainDB: Double
        var presenceHz: Double
        var presenceGainDB: Double
        var presenceQ: Double

        /// Level 1 is build 96's curve, to the decibel. Anybody who has it switched
        /// on and likes it must hear exactly what they heard before.
        static let one = Curve(
            highPassHz: 80, mudHz: 0, mudGainDB: 0,
            presenceHz: 3000, presenceGainDB: 4, presenceQ: 0.9
        )

        /// Where the low-mid dip arrives, gently. Halfway between the two either
        /// side of it in all three moves.
        static let two = Curve(
            highPassHz: 90, mudHz: 350, mudGainDB: -1.5,
            presenceHz: 3000, presenceGainDB: 5, presenceQ: 0.9
        )

        /// The top of the scale, and judged by ear to be as far as this should go.
        static let three = Curve(
            highPassHz: 100, mudHz: 350, mudGainDB: -3,
            presenceHz: 3000, presenceGainDB: 6, presenceQ: 0.9
        )

        static func forLevel(_ level: AudioLevel) -> Curve? {
            switch level {
            case .off: nil
            case .one: .one
            case .two: .two
            case .three: .three
            }
        }
    }

    /// One prepared filter per level, all three built when the format is known.
    private nonisolated(unsafe) static var setups: [vDSP_biquad_Setup?] = [nil, nil, nil, nil]

    /// Filter memory, **one run per channel**, in plain C storage.
    private nonisolated(unsafe) static var delays: UnsafeMutablePointer<Float>?
    /// Floats per channel: two per section plus two, at the deepest curve, so one
    /// allocation serves whichever level is chosen.
    private nonisolated(unsafe) static var delayStride = 0
    private nonisolated(unsafe) static var channels = 0

    /// The level the delays were last cleared for, so a change can reset them.
    private nonisolated(unsafe) static var activeLevel = -1

    static let maximumSections = 3

    static func build(sampleRate: Double, channels channelCount: Int) {
        destroy()
        guard sampleRate > 0 else { return }

        for level in AudioLevel.allCases where level.isOn {
            guard let curve = Curve.forLevel(level) else { continue }
            var coefficients = highPass(sampleRate: sampleRate, cutoff: curve.highPassHz)
            // Only where the level asks for it: a peaking section at 0 dB is not
            // free, it is two more multiplies per sample for nothing.
            if curve.mudGainDB != 0 {
                coefficients += peaking(
                    sampleRate: sampleRate, frequency: curve.mudHz,
                    gainDB: curve.mudGainDB, q: 0.8
                )
            }
            coefficients += peaking(
                sampleRate: sampleRate, frequency: curve.presenceHz,
                gainDB: curve.presenceGainDB, q: curve.presenceQ
            )
            setups[level.rawValue] = vDSP_biquad_CreateSetup(
                coefficients, vDSP_Length(coefficients.count / 5)
            )
        }

        channels = max(channelCount, 1)
        delayStride = 2 * maximumSections + 2
        let total = channels * delayStride
        let storage = UnsafeMutablePointer<Float>.allocate(capacity: total)
        storage.initialize(repeating: 0, count: total)
        delays = storage
        activeLevel = -1
    }

    static func destroy() {
        for index in setups.indices {
            if let setup = setups[index] { vDSP_biquad_DestroySetup(setup) }
            setups[index] = nil
        }
        if let delays {
            delays.deinitialize(count: channels * delayStride)
            delays.deallocate()
        }
        delays = nil
        channels = 0
        delayStride = 0
        activeLevel = -1
    }

    /// The filter for a level, or nil when it is off or nothing was built.
    static func setup(for level: AudioLevel) -> vDSP_biquad_Setup? {
        guard level.isOn, setups.indices.contains(level.rawValue) else { return nil }
        return setups[level.rawValue]
    }

    /// Zeroes every channel's memory. No allocation — this runs on the audio
    /// thread when the level changes, and starting a different curve from the old
    /// one's state is a transient nobody needs to hear.
    static func clearDelays(for level: AudioLevel) {
        guard activeLevel != level.rawValue else { return }
        activeLevel = level.rawValue
        guard let delays else { return }
        delays.update(repeating: 0, count: channels * delayStride)
    }

    /// One channel's filter memory.
    static func delay(forChannel index: Int) -> UnsafeMutablePointer<Float>? {
        guard let delays, index < channels else { return nil }
        return delays.advanced(by: index * delayStride)
    }

    /// Second-order Butterworth high-pass, normalised so a0 is 1.
    static func highPass(sampleRate: Double, cutoff: Double) -> [Double] {
        let omega = 2 * Double.pi * cutoff / sampleRate
        let alpha = sin(omega) / (2 * 0.7071)
        let cosOmega = cos(omega)

        let b0 = (1 + cosOmega) / 2
        let b1 = -(1 + cosOmega)
        let b2 = (1 + cosOmega) / 2
        let a0 = 1 + alpha
        let a1 = -2 * cosOmega
        let a2 = 1 - alpha
        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }

    /// Peaking EQ, used for both the low-mid dip and the presence lift — a cut is
    /// the same section with a negative gain.
    private static func peaking(
        sampleRate: Double, frequency: Double, gainDB: Double, q: Double
    ) -> [Double] {
        let amplitude = pow(10, gainDB / 40)
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) / (2 * q)
        let cosOmega = cos(omega)

        let b0 = 1 + alpha * amplitude
        let b1 = -2 * cosOmega
        let b2 = 1 - alpha * amplitude
        let a0 = 1 + alpha / amplitude
        let a1 = -2 * cosOmega
        let a2 = 1 - alpha / amplitude
        return [b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0]
    }
}

// MARK: - Leveller

/// The gain law, as plain arithmetic on one number at a time.
struct LevellerLaw: Sendable {
    /// Where speech is aimed, in dBFS as a short-term RMS. A conversational
    /// podcast sits around here when it is well produced, so a show already at the
    /// target is left alone.
    var targetDB: Float = -20

    /// How completely a difference from the target is corrected, 0 to 1.
    var strength: Float = 0.7

    /// The most it will ever lift. Beyond about this, tape hiss, room tone and
    /// breathing come up with the voice and the cure is worse than the complaint.
    var maxBoostDB: Float = 12
    /// The most it will ever hold back. Cuts need less range than boosts: a loud
    /// talker is already audible, and the point is only to stop them dominating.
    var maxCutDB: Float = 9

    /// Below this, nothing is being said.
    var floorDB: Float = -50

    /// How long the gain takes to travel, in seconds. Rising slowly and falling
    /// quickly is the asymmetry described on `Leveller`; the aggressive level
    /// shortens both.
    var riseSeconds: Float = 0.9
    var fallSeconds: Float = 0.15

    /// Correction for a measured level, in dB. Zero means leave it alone.
    func correctionDB(forLevelDB levelDB: Float) -> Float {
        guard levelDB > floorDB else { return .nan }
        let wanted = (targetDB - levelDB) * strength
        return min(max(wanted, -maxCutDB), maxBoostDB)
    }

    /// Barely there. For a show that is mostly fine and has one guest who isn't —
    /// it takes the edge off the difference without touching the rest.
    static let one = LevellerLaw(
        strength: 0.5, maxBoostDB: 8, maxCutDB: 6,
        riseSeconds: 1.4, fallSeconds: 0.25
    )

    /// The default, and where most conversation wants to be: audibly evener,
    /// still recognisably a room with people in it.
    static let two = LevellerLaw(
        strength: 0.7, maxBoostDB: 12, maxCutDB: 9,
        riseSeconds: 0.9, fallSeconds: 0.15
    )

    /// Broadcast-ish.
    static let three = LevellerLaw(
        strength: 0.9, maxBoostDB: 18, maxCutDB: 12,
        riseSeconds: 0.5, fallSeconds: 0.08
    )

    static func forLevel(_ level: AudioLevel) -> LevellerLaw? {
        switch level {
        case .off: nil
        case .one: .one
        case .two: .two
        case .three: .three
        }
    }
}

/// Evens out the voices inside one episode.
enum Leveller {
    /// The constants in force, replaced when the level changes.
    nonisolated(unsafe) static var law = LevellerLaw.two

    /// dB of gain currently applied. Ramped to across each buffer rather than
    /// stepped, or the change lands as a click.
    nonisolated(unsafe) static var appliedDB: Float = 0
    /// The smoothed measurement the gain is derived from.
    nonisolated(unsafe) static var levelDB: Float = -20

    /// Per-buffer smoothing coefficients, worked out once from the sample rate.
    /// A buffer is roughly 20ms, which is a fine rate at which to move a gain that
    /// is meant to take hundreds of milliseconds to travel.
    nonisolated(unsafe) static var riseCoefficient: Float = 0.08
    nonisolated(unsafe) static var fallCoefficient: Float = 0.3

    /// Never let the output leave headroom this small. Raising quiet speech pushes
    /// peaks toward full scale, and a podcast that clips is worse than one that is
    /// uneven — so the last thing in the chain is a ceiling.
    static let ceiling: Float = 0.891 // -1 dBFS

    /// Frames per buffer, kept so a level change can re-derive its coefficients
    /// without waiting for the next episode.
    nonisolated(unsafe) static var framesPerBuffer: Double = 1024
    nonisolated(unsafe) static var sampleRate: Double = 44_100

    static func build(sampleRate: Double, framesPerBuffer: Double = 1024) {
        self.sampleRate = sampleRate
        self.framesPerBuffer = framesPerBuffer
        adopt(law)
    }

    /// Takes a set of constants and works out the per-buffer coefficients for them.
    static func adopt(_ newLaw: LevellerLaw) {
        law = newLaw
        // Time constants expressed as buffers rather than samples, since the gain
        // is recomputed once per buffer.
        let bufferSeconds = Float(framesPerBuffer / sampleRate)
        riseCoefficient = coefficient(seconds: law.riseSeconds, buffer: bufferSeconds)
        fallCoefficient = coefficient(seconds: law.fallSeconds, buffer: bufferSeconds)
        reset()
    }

    static func reset() {
        appliedDB = 0
        levelDB = law.targetDB
    }

    /// One-pole coefficient for a given time constant.
    private static func coefficient(seconds: Float, buffer: Float) -> Float {
        guard seconds > 0, buffer > 0 else { return 1 }
        return 1 - exp(-buffer / seconds)
    }

    /// Where the gain should be after seeing a buffer at `measuredDB`.
    static func advance(measuredDB: Float) -> Float {
        let correction = law.correctionDB(forLevelDB: measuredDB)
        // Under the floor: hold. Not "go to zero" — that would duck the tail of a
        // sentence as it falls quiet, which is audible as a swallow.
        guard !correction.isNaN else { return appliedDB }

        // Down fast, up slow. See the note on the type.
        let coefficient = correction < appliedDB ? fallCoefficient : riseCoefficient
        appliedDB += (correction - appliedDB) * coefficient
        return appliedDB
    }
}

// MARK: - Tap callbacks
//
// C function pointers, so they capture nothing and touch no Swift state beyond
// the atomics above. The process callback runs on a realtime audio thread: no
// allocation, no locks, no logging.

private let tapInit: MTAudioProcessingTapInitCallback = { _, _, tapStorageOut in
    tapStorageOut.pointee = nil
}

private let tapFinalize: MTAudioProcessingTapFinalizeCallback = { _ in }

private let tapPrepare: MTAudioProcessingTapPrepareCallback = { _, maxFrames, processingFormat in
    let format = processingFormat.pointee
    let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        && format.mBitsPerChannel == 32
    AudioEnhancement.formatIsFloat.store(isFloat, ordering: .relaxed)
    if isFloat {
        VoiceFilter.build(
            sampleRate: format.mSampleRate,
            channels: Int(format.mChannelsPerFrame)
        )
        Leveller.build(sampleRate: format.mSampleRate, framesPerBuffer: Double(maxFrames))
    }
}

private let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in
    VoiceFilter.destroy()
    Leveller.reset()
}

private let tapProcess: MTAudioProcessingTapProcessCallback = {
    tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in

    let status = MTAudioProcessingTapGetSourceAudio(
        tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut
    )
    guard status == noErr else { return }

    // A format the filters were never built for: hand the audio back exactly as it
    // arrived. The tap stays installed either way, so switching a setting takes
    // effect on the next buffer rather than the next episode.
    guard AudioEnhancement.formatIsFloat.load(ordering: .relaxed) else { return }

    // Nothing is built here. Every curve was prepared when the format arrived, so
    // a level change costs a pointer read and a memset of the filter memory — no
    // allocator, no free, nothing that can block this thread.
    let enhancement = AudioLevel(
        rawValue: AudioEnhancement.enhancementLevel.load(ordering: .relaxed)
    ) ?? .off
    VoiceFilter.clearDelays(for: enhancement)

    let wantedLevelling = AudioEnhancement.levellingLevel.load(ordering: .relaxed)
    if let law = LevellerLaw.forLevel(AudioLevel(rawValue: wantedLevelling) ?? .off),
       law.strength != Leveller.law.strength {
        Leveller.adopt(law)
    }

    let curve = VoiceFilter.setup(for: enhancement)
    let shaping = AudioEnhancement.isEnabled.load(ordering: .relaxed) && curve != nil
    let levelling = AudioEnhancement.isLevelling.load(ordering: .relaxed)
    guard shaping || levelling else { return }

    // In place, allocating nothing, which is the rule on this thread.
    let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)

    // Shaping first, so the leveller measures the signal that will actually be heard.
    if shaping, let curve {
        for (channel, buffer) in buffers.enumerated() {
            guard let data = buffer.mData, let delay = VoiceFilter.delay(forChannel: channel) else { continue }
            let samples = data.assumingMemoryBound(to: Float.self)
            let count = vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
            guard count > 0 else { continue }
            vDSP_biquad(curve, delay, samples, 1, samples, 1, count)
        }
    }

    guard levelling else { return }

    // One measurement across every channel, one gain, applied to all of them.
    var meanSquare: Float = 0
    var frames: vDSP_Length = 0
    for buffer in buffers {
        guard let data = buffer.mData else { continue }
        let samples = data.assumingMemoryBound(to: Float.self)
        let count = vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
        guard count > 0 else { continue }
        var channelMean: Float = 0
        vDSP_measqv(samples, 1, &channelMean, count)
        meanSquare += channelMean * Float(count)
        frames += count
    }
    guard frames > 0 else { return }

    let rms = sqrt(meanSquare / Float(frames))
    let measuredDB = rms > 0 ? 20 * log10(rms) : -120

    let fromDB = Leveller.appliedDB
    let toDB = Leveller.advance(measuredDB: measuredDB)
    let startGain = pow(10, fromDB / 20)
    let endGain = pow(10, toDB / 20)

    // Ramped across the buffer, not stepped at its edge. A gain that jumps between
    // buffers is a discontinuity in the waveform, which is a click, and at one every
    // 20ms it is a buzz. Each channel starts the ramp from the same place.
    for buffer in buffers {
        guard let data = buffer.mData else { continue }
        let samples = data.assumingMemoryBound(to: Float.self)
        let count = vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
        guard count > 0 else { continue }
        var gain = startGain
        var step = (endGain - startGain) / Float(count)
        vDSP_vrampmul(samples, 1, &gain, &step, samples, 1, count)
    }

    // The ceiling, last, and once for the whole frame.
    var peak: Float = 0
    for buffer in buffers {
        guard let data = buffer.mData else { continue }
        let samples = data.assumingMemoryBound(to: Float.self)
        let count = vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
        guard count > 0 else { continue }
        var channelPeak: Float = 0
        vDSP_maxmgv(samples, 1, &channelPeak, count)
        peak = max(peak, channelPeak)
    }

    guard peak > Leveller.ceiling else { return }
    var scale = Leveller.ceiling / peak
    for buffer in buffers {
        guard let data = buffer.mData else { continue }
        let samples = data.assumingMemoryBound(to: Float.self)
        let count = vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float>.size)
        guard count > 0 else { continue }
        vDSP_vsmul(samples, 1, &scale, samples, 1, count)
    }
}
