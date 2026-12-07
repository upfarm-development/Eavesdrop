import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

/// A record of every background wake, kept so the question "why no notification?" has an answer.
@MainActor
enum BackgroundActivity {
    struct Entry: Codable, Identifiable, Sendable {
        /// What got the app out of bed.
        enum Kind: String, Codable, Sendable {
            /// The `BGAppRefreshTask` iOS schedules itself.
            case timed
            /// A pulse — see `NewEpisodePush`.
            case push
        }

        var at: Date
        /// False when iOS cut the sweep short before it finished.
        var finished: Bool
        /// Alerts posted during this wake.
        var alerts: Int
        /// Optional because entries written before pushes existed carry no answer, and a
        /// synthesised decoder treats a missing key as a failure rather than a default — which
        /// would throw the whole log away on the first read after updating.
        var kind: Kind?

        var id: Date { at }
    }

    private static let key = "backgroundActivityLog"
    private static let limit = 12

    /// Counted for the wake in progress; `announce` bumps it.
    private static var alertsThisRun = 0
    private static var kindThisRun = Entry.Kind.timed

    static func began(kind: Entry.Kind = .timed) {
        alertsThisRun = 0
        kindThisRun = kind
    }

    static func countAlert() {
        alertsThisRun += 1
    }

    static func ended(finished: Bool) {
        var log = entries
        log.append(Entry(at: .now, finished: finished, alerts: alertsThisRun, kind: kindThisRun))
        if log.count > limit { log.removeFirst(log.count - limit) }
        if let data = try? JSONEncoder().encode(log) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Oldest first.
    static var entries: [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let log = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return log
    }

    static var lastRun: Entry? { entries.last }

    /// What iOS will actually do with an alert once the app posts one.
    struct Delivery: Sendable {
        var authorised: Bool
        var banners: Bool
        var inNotificationCentre: Bool
        var heldForSummary: Bool

        /// The one that explains a missing alert, if any of them do.
        var problem: String? {
            if !authorised { return "Notifications are off for Eavesdrop in iOS Settings." }
            if heldForSummary { return "Scheduled Summary is holding alerts until its delivery time." }
            if !banners && inNotificationCentre { return "Banners are off — alerts go straight to Notification Centre." }
            if !banners && !inNotificationCentre { return "Alerts are allowed but have nowhere to appear." }
            return nil
        }
    }

    static func delivery() async -> Delivery {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let authorised = switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
        return Delivery(
            authorised: authorised,
            banners: settings.alertSetting == .enabled,
            inNotificationCentre: settings.notificationCenterSetting == .enabled,
            heldForSummary: settings.scheduledDeliverySetting == .enabled
        )
    }

    /// The last attempt to ask iOS for a wake, and what it said.
    struct Attempt: Codable, Sendable {
        var at: Date
        /// Nil when iOS accepted it.
        var failure: String?
    }

    private static let attemptKey = "backgroundScheduleAttempt"

    static func noteScheduled(failure: Error?) {
        let attempt = Attempt(at: .now, failure: failure.map(describe))
        if let data = try? JSONEncoder().encode(attempt) {
            UserDefaults.standard.set(data, forKey: attemptKey)
        }
    }

    static var lastAttempt: Attempt? {
        guard let data = UserDefaults.standard.data(forKey: attemptKey) else { return nil }
        return try? JSONDecoder().decode(Attempt.self, from: data)
    }

    /// Plain words for the three refusals that actually happen, because
    /// "BGTaskSchedulerErrorDomain error 1" tells a reader nothing they can act
    /// on. Anything else is reported as itself rather than guessed at.
    private static func describe(_ error: Error) -> String {
        guard let code = (error as? BGTaskScheduler.Error)?.code else {
            return error.localizedDescription
        }
        switch code {
        case .unavailable:
            return "This device cannot run background checks. Background App Refresh may be off for Eavesdrop, or the device is in Low Power Mode."
        case .notPermitted:
            return "iOS refused the request. Background App Refresh is off for Eavesdrop, or restricted on this device."
        case .tooManyPendingTaskRequests:
            return "Too many checks are already queued."
        // A plain default rather than `@unknown default`: this enum is not
        // frozen, and the compiler wants a case for the ones this SDK knows
        // about that are not named above.
        default:
            return error.localizedDescription
        }
    }

    /// Whether iOS is currently holding a request to wake us.
    static func hasPendingWake() async -> Bool {
        await !BGTaskScheduler.shared.pendingTaskRequests().isEmpty
    }

    /// The two system switches that stop a wake before this app has any say, and which it can only
    /// report.
    struct Gates: Sendable {
        var refresh: UIBackgroundRefreshStatus
        var lowPower: Bool

        /// Named in the order they need fixing, and nil when neither is in the way.
        var problem: String? {
            switch refresh {
            case .denied:
                return "Background App Refresh is off for Eavesdrop, in iOS Settings › General › Background App Refresh. Nothing can be checked in the background until it is on."
            case .restricted:
                return "Background App Refresh is restricted on this device, so iOS will not wake the app at all."
            default:
                break
            }
            if lowPower {
                return "Low Power Mode is on, and iOS suspends background checks while it is. They resume when it goes off."
            }
            return nil
        }
    }

    static func gates() -> Gates {
        Gates(
            refresh: UIApplication.shared.backgroundRefreshStatus,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }
}
