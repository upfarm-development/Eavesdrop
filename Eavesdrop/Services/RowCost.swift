#if DEBUG || PERF_LOGGING
import Foundation
import QuartzCore

/// Counts how many episode rows SwiftUI actually builds per second.
enum RowCost {
    private static var count = 0
    private static var since = CACurrentMediaTime()

    static func built() {
        count += 1
        let now = CACurrentMediaTime()
        let elapsed = now - since
        guard elapsed >= 1 else { return }
        if count > 0 {
            let built = count
            Task { @MainActor in
                Diagnostics.log("rows built: \(built) in the last second")
            }
        }
        count = 0
        since = now
    }
}
#endif
