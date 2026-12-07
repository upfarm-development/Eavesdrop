import BackgroundTasks
import Foundation
import SwiftData

/// Keeps the library current without anyone pulling to refresh.
@MainActor
enum BackgroundRefresh {
    /// Must stay in step with `BGTaskSchedulerPermittedIdentifiers` in the
    /// Info.plist — a mismatch makes registration fail silently and the task
    /// simply never runs.
    static let identifier = "com.example.Eavesdrop.refresh"

    /// How soon the system may wake us. It treats this as the earliest permitted
    /// time, not a promise — iOS decides the real cadence from usage patterns.
    private static let interval: TimeInterval = 30 * 60

    private static var container: ModelContainer?

    /// Must be called before the app finishes launching, or the scheduler refuses
    /// the registration outright.
    static func register(container: ModelContainer) {
        self.container = container

        // The Bool this returns was thrown away here too, the same mistake `try?` was for the
        // submit side below — a registration `register()` silently refuses looks identical to one
        // that succeeded, from inside the app.
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            Task { @MainActor in handle(task) }
        }
        Diagnostics.log("bg: register returned \(registered)")
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)

        // The error is the answer, and this used to throw it away.
        do {
            try BGTaskScheduler.shared.submit(request)
            BackgroundActivity.noteScheduled(failure: nil)
            // Gates only ever got read when someone opened Additional Settings, which is never the
            // moment that matters — Low Power Mode toggled on for an hour overnight and off again
            // leaves no trace there.
            let gates = BackgroundActivity.gates()
            Diagnostics.log("bg: submitted, earliest \(Int(interval / 60))min out, gates=\(gates.problem ?? "clear")")
            // Logged here because this fires as the app leaves the foreground,
            // which is the moment iOS decides whether it is worth keeping.
            Diagnostics.log(Diagnostics.footprint())
            // Asked again a moment later, because accepted and still held are two different things
            // and the gap between them is the whole mystery on one of the test phones: iOS takes
            // the request, then is not holding it seconds afterwards.
            Task {
                try? await Task.sleep(for: .seconds(5))
                let pending = await BGTaskScheduler.shared.pendingTaskRequests()
                Diagnostics.log("bg: 5s after submit, \(pending.count) pending"
                    + (pending.first.map { " (earliest \($0.earliestBeginDate.map(String.init(describing:)) ?? "none"))" } ?? ""))
            }
        } catch {
            BackgroundActivity.noteScheduled(failure: error)
            Diagnostics.log("bg: submit refused — \(error.localizedDescription)")
        }
    }

    /// Puts the chain back if iOS is no longer holding a request for us.
    static func rearmIfDropped(context: String) async {
        let pending = await BGTaskScheduler.shared.pendingTaskRequests()
        Diagnostics.log("bg: \(context) check, \(pending.count) pending")
        guard pending.isEmpty else { return }
        Diagnostics.log("bg: nothing pending, re-arming")
        schedule()
    }

#if DEBUG
    /// Runs a real background launch on demand.
    static func simulateLaunch() {
        let scheduler = BGTaskScheduler.shared as AnyObject
        let selector = NSSelectorFromString("_simulateLaunchForTaskWithIdentifier:")
        guard scheduler.responds(to: selector) else { return }
        _ = scheduler.perform(selector, with: identifier)
    }
#endif

    /// One sweep, whichever thing started it.
    static func sweep(container: ModelContainer) async -> Bool {
        let context = ModelContext(container)
        let settings = AppSettings.current(in: context)
        let store = LibraryStore()
        store.configure(context: context, settings: settings)

        // The shared services are configured by the first screen, and a wake like this one builds
        // no screens.
        if !AutomationEngine.shared.isConfigured {
            AutomationEngine.shared.configure(context: context, settings: settings)
        }
        if !DownloadManager.shared.isConfigured {
            DownloadManager.shared.configure(context: context)
        }

        await store.refreshAll()

        // Expiration cancels the sweep partway through, and maintenance
        // deletes played episodes — not something to run against a library
        // that is only half up to date.
        guard !Task.isCancelled else { return false }
        AutomationEngine.shared.runMaintenance()
        return true
    }

    /// The container the sweep builds its context from, for the entry points
    /// that have no other way to reach it. Set by `register`.
    static var registeredContainer: ModelContainer? { container }

    private static func handle(_ task: BGAppRefreshTask) {
        // The line that has never appeared on one of the test phones. If it shows
        // up in a log, iOS is waking the app and the problem is elsewhere; if it
        // never does, the request is being dropped before it is ever run.
        Diagnostics.log("bg: WOKE — iOS launched the refresh task")
        // Queue the next one first: if this run is killed, the chain survives.
        schedule()
        BackgroundActivity.began()

        guard let container else {
            task.setTaskCompleted(success: false)
            return
        }

        // `.utility` rather than the inherited default.
        let work = Task(priority: .utility) { @MainActor () -> Bool in
            await sweep(container: container)
        }

        task.expirationHandler = {
            work.cancel()
        }

        Task { @MainActor in
            // The work never throws, so its result is the honest answer about whether the sweep
            // finished.
            let finished = await work.value
            BackgroundActivity.ended(finished: finished)
            task.setTaskCompleted(success: finished)
        }
    }
}
