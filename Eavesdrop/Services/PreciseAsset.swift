import AVFoundation
import Foundation

/// The one place a local file is opened for timing-sensitive work, so measuring an episode and
/// playing it cannot disagree about where anything is.
enum PreciseAsset {
    static func make(url: URL) -> AVURLAsset {
        guard url.isFileURL else { return AVURLAsset(url: url) }
        return AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    }
}
