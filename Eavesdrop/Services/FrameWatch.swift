#if DEBUG || PERF_LOGGING
import QuartzCore
import UIKit

/// Frame-time watchdog, for telling "this feels janky" from an actual number.
@MainActor
final class FrameWatch {
    static let shared = FrameWatch()

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var windowStart: CFTimeInterval = 0
    private var frames = 0
    private var hitches = 0
    private var worst: CFTimeInterval = 0
    /// Worst amount by which the main actor was late to pick up scheduled work,
    /// over the current second, in milliseconds.
    private var worstLatency: Double = 0

    /// Longer than any stall a running app can produce, and shorter than any time
    /// worth spending in the background. Two seconds is comfortably between them.
    private static let suspensionThreshold: CFTimeInterval = 2

    /// On whenever diagnostics are, and never otherwise.
    static func startIfRequested() {
        guard Diagnostics.isEnabled else { return }
        shared.start()
    }

    private func start() {
        guard link == nil else { return }
        let displayLink = CADisplayLink(target: self, selector: #selector(tick(_:)))
        displayLink.add(to: .main, forMode: .common)
        link = displayLink
        startLatencyProbe()
        Diagnostics.log("frame watch armed")
    }

    /// Measures how late the main actor is to run work that was already due.
    private func startLatencyProbe() {
        Task { @MainActor [weak self] in
            while !Task.isCancelled, self != nil {
                let due = CFAbsoluteTimeGetCurrent() + 0.05
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                worstLatency = max(worstLatency, (CFAbsoluteTimeGetCurrent() - due) * 1000)
            }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        defer { last = now }

        guard last > 0 else {
            windowStart = now
            Diagnostics.log("first frame delivered")
            return
        }

        // `duration` is the display's nominal frame time, which follows ProMotion
        // rather than being a fixed 1/60.
        let expected = link.duration > 0 ? link.duration : 1.0 / 60
        let delta = now - last

        // A gap this long is not a dropped frame, it is the app having been suspended: a display
        // link stops ticking in the background and resumes when the app comes forward, so the first
        // tick back looks like one frame that took as long as the app…
        guard delta < Self.suspensionThreshold else {
            windowStart = now
            frames = 0
            hitches = 0
            worst = 0
            worstLatency = 0
            return
        }

        frames += 1
        if delta > expected * 1.5 { hitches += 1 }
        worst = max(worst, delta)

        guard now - windowStart >= 1 else { return }
        // Only seconds that actually stuttered, so a soak test doesn't produce a line per second of
        // smooth scrolling.
        if hitches > 0 || worst > 0.1 || worstLatency > 50 {
            Diagnostics.log(String(
                format: "frames fps=%d hitches=%d worst=%.0fms mainLate=%.0fms",
                frames, hitches, worst * 1000, worstLatency
            ))
        }
        frames = 0
        hitches = 0
        worst = 0
        worstLatency = 0
        windowStart = now
    }
}
#endif
