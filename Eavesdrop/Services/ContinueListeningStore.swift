import Foundation
import Observation
import SwiftData

/// Holds the Continue Listening row's contents outside the view that draws it.
@MainActor
@Observable
final class ContinueListeningStore {
    static let shared = ContinueListeningStore()

    private(set) var entries: [ContinueListeningEntry] = []

    /// What the cached entries were derived from, so a rebuild happens when
    /// something actually changed rather than when a view happened to reappear.
    @ObservationIgnored private var derivedFrom: String?

    private init() {}

    func refresh(key: String, in context: ModelContext) {
        guard derivedFrom != key else { return }
        derivedFrom = key

#if DEBUG || PERF_LOGGING
        let started = CFAbsoluteTimeGetCurrent()
        entries = ContinueListening.entries(in: context)
        let took = (CFAbsoluteTimeGetCurrent() - started) * 1000
        Diagnostics.log(String(format: "continue listening: %d cards in %.1fms", entries.count, took))
#else
        entries = ContinueListening.entries(in: context)
#endif
    }

    /// Forces the next refresh to do the work, whatever the key says.
    func invalidate() { derivedFrom = nil }
}
