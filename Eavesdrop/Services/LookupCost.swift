#if DEBUG || PERF_LOGGING
import Foundation
import QuartzCore

/// Counts how often the feed-URL-to-show lookup reaches the store.
enum LookupCost {
    private static var fetches = 0
    private static var since = CACurrentMediaTime()

    static func fetched() {
        fetches += 1
        let now = CACurrentMediaTime()
        guard now - since >= 1 else { return }
        let count = fetches
        fetches = 0
        since = now
        guard count > 0 else { return }
        Task { @MainActor in
            Diagnostics.log("podcast lookups: \(count) store fetches in the last second")
        }
    }
}
#endif
