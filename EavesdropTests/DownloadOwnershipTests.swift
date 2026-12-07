import Foundation
import Testing

@testable import Eavesdrop

/// Which download callbacks are allowed to touch an episode.
struct DownloadOwnershipTests {
    @Test("a task that has been replaced by a newer one is superseded")
    func replacedTaskIsSuperseded() {
        #expect(DownloadManager.isSuperseded(current: 7, callback: 3))
    }

    @Test("the task that owns the episode is not")
    func owningTaskIsCurrent() {
        #expect(!DownloadManager.isSuperseded(current: 7, callback: 7))
    }

    /// A download that finished while the app was not running is reported to a
    /// process that has not yet rebuilt its list of tasks. Treating "nobody
    /// owns this" as stale threw those files away.
    @Test("no owner at all is a relaunch or a cancel, not a replacement")
    func noOwnerIsNotSuperseded() {
        #expect(!DownloadManager.isSuperseded(current: nil, callback: 7))
    }
}

/// Whether a new download joins the in-app line or goes straight to the session.
struct DownloadQueueTests {
    @Test("on screen, past the cap, it waits its turn")
    func holdsPastTheCapOnScreen() {
        #expect(DownloadManager.shouldHold(running: 3, limit: 3, appIsActive: true))
    }

    @Test("on screen, under the cap, it starts")
    func startsUnderTheCap() {
        #expect(!DownloadManager.shouldHold(running: 2, limit: 3, appIsActive: true))
    }

    /// The line lives in this process's memory, and a process off screen is about
    /// to be suspended with nobody left to start the next one.
    @Test("off screen it never waits, however many are running")
    func neverHoldsOffScreen() {
        #expect(!DownloadManager.shouldHold(running: 3, limit: 3, appIsActive: false))
        #expect(!DownloadManager.shouldHold(running: 40, limit: 3, appIsActive: false))
    }
}

/// What the Downloading sheet says about each transfer, and what it offers.
struct TransferPhaseTests {
    private func phase(
        _ status: DownloadStatus,
        active: Bool = false,
        waiting: Bool = false,
        parked: Bool = false,
        progress: Bool = false
    ) -> TransferPhase {
        .phase(status: status, isActive: active, isWaiting: waiting, isParked: parked, hasProgress: progress)
    }

    @Test("a running transfer with a known size is downloading")
    func running() {
        #expect(phase(.downloading, active: true, progress: true) == .downloading)
    }

    @Test("a running transfer with no size yet is still starting")
    func starting() {
        #expect(phase(.queued, active: true) == .starting)
    }

    @Test("in the app's line is waiting its turn")
    func waitingTurn() {
        #expect(phase(.queued, waiting: true) == .waitingTurn)
    }

    @Test("held for Wi-Fi is parked, even though a task exists")
    func parked() {
        #expect(phase(.queued, active: true, parked: true) == .parked)
    }

    @Test("queued with nothing carrying it and nothing holding it is stopped")
    func stopped() {
        #expect(phase(.queued) == .stopped)
        #expect(phase(.downloading) == .stopped)
    }

    @Test("paused and failed come from the status, whatever else is true")
    func statusWins() {
        #expect(phase(.paused, active: true, waiting: true) == .paused)
        #expect(phase(.failed, active: true, parked: true) == .failed)
    }

    @Test("the list runs from what is happening to what needs a decision")
    func order() {
        let sorted: [TransferPhase] = [.failed, .paused, .downloading, .waitingTurn, .parked].sorted()
        #expect(sorted == [.downloading, .waitingTurn, .parked, .paused, .failed])
    }

    @Test("only something running or waiting can be paused")
    func pausable() {
        #expect(TransferPhase.downloading.canPause)
        #expect(TransferPhase.waitingTurn.canPause)
        #expect(!TransferPhase.paused.canPause)
        #expect(!TransferPhase.failed.canPause)
    }

    @Test("the summary counts each kind and skips the empty ones")
    func summary() {
        let line = TransferPhase.summary([.downloading, .starting, .waitingTurn, .stopped, .waitingTurn, .failed])
        #expect(line == "2 downloading · 3 waiting · 1 failed")
        #expect(TransferPhase.summary([.paused]) == "1 paused")
        #expect(TransferPhase.summary([]) == "")
    }
}
