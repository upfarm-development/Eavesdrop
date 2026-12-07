#if DEBUG || PERF_LOGGING
import Foundation

/// How a sweep's conditional requests actually went.
enum FeedFetchTally {
    @MainActor private static var notModified = 0
    @MainActor private static var sameBody = 0
    @MainActor private static var sameBodyBytes = 0
    @MainActor private static var changed = 0
    @MainActor private static var changedBytes = 0
    @MainActor private static var worst: [(String, Int)] = []

    static func noteNotModified() {
        Task { @MainActor in notModified += 1 }
    }

    static func noteSameBody(feedURL: String, bytes: Int) {
        Task { @MainActor in
            sameBody += 1
            sameBodyBytes += bytes
            worst.append((feedURL, bytes))
        }
    }

    static func noteChanged(bytes: Int) {
        Task { @MainActor in
            changed += 1
            changedBytes += bytes
        }
    }

    @MainActor
    static func report() {
        guard notModified + sameBody + changed > 0 else { return }
        Diagnostics.log(String(
            format: "sweep fetches: %d not-modified, %d sent a body that had not changed (%.1fMB wasted), %d actually changed (%.1fMB)",
            notModified, sameBody, Double(sameBodyBytes) / 1_048_576,
            changed, Double(changedBytes) / 1_048_576
        ))
        for (feed, bytes) in worst.sorted(by: { $0.1 > $1.1 }).prefix(8) {
            Diagnostics.log(String(format: "  ignored our validators: %.2fMB  %@", Double(bytes) / 1_048_576, feed))
        }
        notModified = 0; sameBody = 0; sameBodyBytes = 0
        changed = 0; changedBytes = 0; worst = []
    }
}
#endif
