import AVFoundation

// Stand-ins for the engine that shortens pauses, which is not published. They have the same
// shape as the real types and do nothing, so everything that calls them compiles and plays the
// whole file: no map is ever found, and a trimmed item can never be built.

struct SilenceMap: Codable, Sendable, Equatable {
    var duration: Double = 0
}

enum SilenceMapStore {
    static func read(for audio: URL) -> SilenceMap? { nil }
    static func map(for audio: URL) async -> SilenceMap? { nil }
    static func remove(for audio: URL) {}
}

struct TrimTimeline: Sendable, Equatable {
    struct Segment: Sendable, Equatable {}

    var segments: [Segment] = []
    var sourceDuration: Double = 0
    var playDuration: Double = 0
    var removed: Double { sourceDuration - playDuration }

    func playTime(forSource source: Double) -> Double { source }
    func sourceTime(forPlay play: Double) -> Double { play }
}

struct TrimTally: Sendable, Equatable {
    private(set) var saved: Double = 0

    mutating func land(atPlay play: Double, in timeline: TrimTimeline?) {}

    @discardableResult
    mutating func advance(toPlay play: Double, in timeline: TrimTimeline, rate: Double) -> Bool { false }

    mutating func reset() { saved = 0 }
}

enum TrimmedItemBuilder {
    struct Trimmed {
        var item: AVPlayerItem
        var timeline: TrimTimeline
        var availability: AudioEnhancement.Availability
    }

    struct Unavailable: Error {}

    static func build(fileAt url: URL, map: SilenceMap) async throws -> Trimmed {
        throw Unavailable()
    }

    static func addSpliceRamps(
        to parameters: AVMutableAudioMixInputParameters,
        at splices: [Double],
        timescale: CMTimeScale = 48_000
    ) {}
}
