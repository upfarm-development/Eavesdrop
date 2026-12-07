#if DEBUG || PERF_LOGGING
import Foundation
import QuartzCore
import SwiftUI

/// Records every distinct size the player's cover is asked to be.
enum ArtSizeProbe {
    private static var lastSide: CGFloat = -1
    private static var lastContainer: CGSize = .zero

    @MainActor
    static func note(slot: CGFloat, side: CGFloat, playing: Bool, size: CGSize) {
        guard abs(side - lastSide) > 0.5 || size != lastContainer else { return }
        let containerMoved = size != lastContainer
        lastSide = side
        lastContainer = size
        Diagnostics.log(String(
            format: "cover: side %.1f, slot %.1f, %@%@",
            side, slot,
            playing ? "playing" : "paused",
            containerMoved
                ? String(format: " — container now %.1fx%.1f", size.width, size.height)
                : ""
        ))
    }
}
#endif
