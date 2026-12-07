import CryptoKit
import Foundation
import Observation
import os
import SwiftData
import UIKit

struct DownloadProgress: Equatable, Sendable {
    var fractionCompleted: Double
    var bytesWritten: Int64
    var bytesExpected: Int64

    var isIndeterminate: Bool { bytesExpected <= 0 }
}

/// One transfer's progress, observed on its own.
@Observable
final class ProgressBox {
    var value: DownloadProgress

    init(_ value: DownloadProgress) { self.value = value }
}

/// Downloads episode audio on a background URLSession so transfers survive the app
/// being suspended, and mirrors completion back into SwiftData.
@MainActor
@Observable
final class DownloadManager: NSObject {
    static let shared = DownloadManager()

    /// Untracked on purpose: `active` is the observable signal for *whether* a
    /// row has a transfer, and each box is the observable signal for how far
    /// along it is. Keeping the container itself out of it is the whole point.
    @ObservationIgnored private var progressBoxes: [String: ProgressBox] = [:]
    /// How many transfers run at once.
    static let maxConcurrent = 3

    /// Episode IDs waiting on an in-flight or queued transfer.
    private(set) var active: Set<String> = []
    /// Requested, not yet started, in the order they were asked for. Observable
    /// because a row showing "Waiting" has to know it is queued behind others
    /// rather than stopped.
    private(set) var waiting: [String] = []
    private(set) var lastError: String?
    /// Why each failed download failed, by episode. Kept per transfer because
    /// `lastError` is one line for the whole app, and a list of three failures
    /// with nothing to say what happened to which is not much of a list.
    private(set) var failureReasons: [String: String] = [:]
    /// How far a paused download had got, so its row still shows a bar rather
    /// than going blank the moment it is put down.
    private(set) var heldProgress: [String: DownloadProgress] = [:]

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    /// Episodes already retried on their original, unupgraded URL, so a host that
    /// is simply down doesn't loop.
    @ObservationIgnored private var retriedInsecure: Set<String> = []
    /// Episodes already flipped to .downloading, so the status write happens once
    /// per transfer rather than once per chunk.
    @ObservationIgnored private var markedDownloading: Set<String> = []
    @ObservationIgnored private var lastProgressPublish: [String: CFAbsoluteTime] = [:]

#if DEBUG || PERF_LOGGING
    @ObservationIgnored private var progressCallbacks = 0
    @ObservationIgnored private var progressPublishes = 0
#endif
    /// Set by the app delegate when iOS relaunches us to finish background transfers.
    @ObservationIgnored var backgroundCompletionHandler: (() -> Void)?

    @ObservationIgnored private lazy var session: URLSession = {
        // iOS keys parked transfers to this string, so changing it strands
        // anything already in flight under the old one.
        let config = URLSessionConfiguration.background(withIdentifier: "com.example.Eavesdrop.downloads")
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private override init() {
        super.init()
    }

    func configure(context: ModelContext) {
        self.context = context
        // Re-adopt transfers that outlived the previous launch.
        Task { await adoptExistingTasks() }
    }

    var isConfigured: Bool { context != nil }

    // MARK: Queries

    /// Reading `active` is what tells a row its download has started or ended;
    /// reading the box's value is what tells it the percentage, and only that row
    /// depends on it.
    func progressBox(for episode: Episode) -> ProgressBox? {
        guard active.contains(episode.id) else { return nil }
        return progressBoxes[episode.id]
    }

    private func publish(_ value: DownloadProgress?, for id: String) {
        guard let value else {
            progressBoxes[id] = nil
            return
        }
        if let box = progressBoxes[id] {
            box.value = value
        } else {
            progressBoxes[id] = ProgressBox(value)
        }
    }

    func isActive(_ episode: Episode) -> Bool {
        active.contains(episode.id)
    }

    // MARK: Commands

    /// Starts a download, or puts it in line.
    func download(
        _ episode: Episode,
        allowCellular: Bool = true,
        preferringSecure: Bool = true,
        jumpQueue: Bool = false,
        force: Bool = false
    ) {
        guard episode.downloadStatus != .downloaded else { return }

        // Busy only if a task is really behind it. An id left in `active` with
        // nothing running — a transfer that ended without telling anyone — used
        // to turn every later request for the episode into a silent no-op.
        if active.contains(episode.id) {
            guard tasks[episode.id] == nil else { return }
            active.remove(episode.id)
        }

        // Said out loud. This used to return without a word, leaving an episode
        // wanted by a rule and absent from Transfers with nothing to say why.
        guard !episode.audioURL.isEmpty, let raw = URL(string: episode.audioURL) else {
            episode.downloadStatus = .failed
            failureReasons[episode.id] = "This episode has no usable audio address."
            lastError = "\(episode.title): no usable audio address"
            save(invalidating: episode.feedURL)
            return
        }

        // https first, always. The insecure original is only used after the secure
        // attempt has actually failed.
        let url = preferringSecure ? raw.secured : raw

        episode.downloadStatus = .queued
        failureReasons[episode.id] = nil
        if episode.addedAt == nil {
            episode.addedAt = .now
            episode.addedByDownload = true
            if let context { EpisodeStateSync.record(episode, in: context) }
        }
        save(invalidating: episode.feedURL)

        // Past the cap it waits its turn.
        guard force || !Self.shouldHold(
            running: active.count,
            limit: Self.maxConcurrent,
            appIsActive: UIApplication.shared.applicationState == .active
        ) else {
            waiting.removeAll { $0 == episode.id }
            if jumpQueue {
                waiting.insert(episode.id, at: 0)
            } else {
                waiting.append(episode.id)
            }
            return
        }

        start(episode, url: url, allowCellular: allowCellular)
    }

    /// Actually opens the transfer. Split from `download` so the queue has one
    /// place to hand work to.
    private func start(_ episode: Episode, url: URL, allowCellular: Bool) {
        waiting.removeAll { $0 == episode.id }

        let task: URLSessionDownloadTask
        if let data = takeResumeData(for: episode.id) {
            // Carries on from where a pause left off. The request, cellular
            // permission included, is inside the data.
            task = session.downloadTask(withResumeData: data)
        } else {
            var request = URLRequest(url: url)
            request.allowsCellularAccess = allowCellular
            request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
            task = session.downloadTask(with: request)
        }
        heldProgress[episode.id] = nil
        task.taskDescription = episode.id
        tasks[episode.id] = task
        active.insert(episode.id)
        publish(DownloadProgress(fractionCompleted: 0, bytesWritten: 0, bytesExpected: 0), for: episode.id)
        task.resume()
    }

    /// Releases a transfer that's parked waiting for Wi-Fi.
    func allowOverCellular(_ episode: Episode) {
        cancel(episode)
        download(episode, allowCellular: true, jumpQueue: true, force: true)
    }

    func cancel(_ episode: Episode) {
        waiting.removeAll { $0 == episode.id }
        tasks[episode.id]?.cancel()
        tasks[episode.id] = nil
        active.remove(episode.id)
        publish(nil, for: episode.id)
        forgetHeldState(for: episode.id)
        if episode.downloadStatus != .downloaded {
            episode.downloadStatus = .none
        }
        save(invalidating: episode.feedURL)
        startNextWaiting()
    }

    // MARK: Pause, resume, retry

    /// Puts a download down without losing what it has already fetched.
    func pause(_ episode: Episode) {
        let id = episode.id
        guard episode.downloadStatus != .downloaded else { return }

        waiting.removeAll { $0 == id }
        if let box = progressBoxes[id], active.contains(id) {
            heldProgress[id] = box.value
        }

        let task = tasks[id]
        // Out of the books before the cancel lands, so its report, which
        // arrives as an error, reads as nobody's and is ignored.
        tasks[id] = nil
        active.remove(id)
        publish(nil, for: id)
        markedDownloading.remove(id)
        lastProgressPublish[id] = nil
        failureReasons[id] = nil

        episode.downloadStatus = .paused
        save(invalidating: episode.feedURL)

        task?.cancel(byProducingResumeData: { data in
            guard let data else { return }
            Task { @MainActor in self.storeResumeData(data, for: id) }
        })
        // Its slot is free.
        startNextWaiting()
    }

    /// Carries on a paused download, ahead of the line. Somebody pressed it.
    func resume(_ episode: Episode) {
        guard episode.downloadStatus == .paused else { return }
        download(episode, allowCellular: currentAllowCellular, jumpQueue: true, force: true)
    }

    /// Starts a queued download now rather than in its turn.
    func startNow(_ episode: Episode) {
        download(episode, allowCellular: currentAllowCellular, jumpQueue: true, force: true)
    }

    /// Tries a failed download again, under today's rules about cellular.
    func retry(_ episode: Episode) {
        guard episode.downloadStatus == .failed else { return }
        retriedInsecure.remove(episode.id)
        download(episode, allowCellular: currentAllowCellular, jumpQueue: true, force: true)
    }

    /// Moves a queued download to the front of the line.
    func moveToFront(_ episode: Episode) {
        guard waiting.contains(episode.id) else { return }
        waiting.removeAll { $0 == episode.id }
        waiting.insert(episode.id, at: 0)
    }

    /// Everything running or in line, put down at once.
    func pauseAll(_ episodes: [Episode]) {
        for episode in episodes where [.queued, .downloading].contains(episode.downloadStatus) {
            pause(episode)
        }
    }

    /// Everything paused, back in the queue — in its turn this time, so forty
    /// of them do not all start together.
    func resumeAll(_ episodes: [Episode]) {
        for episode in episodes where episode.downloadStatus == .paused {
            download(episode, allowCellular: currentAllowCellular)
        }
    }

    func retryAllFailed(_ episodes: [Episode]) {
        for episode in episodes where episode.downloadStatus == .failed {
            retriedInsecure.remove(episode.id)
            download(episode, allowCellular: currentAllowCellular)
        }
    }

    /// Position in the line, starting at one. Nil when it is not in it.
    func queuePosition(of episode: Episode) -> Int? {
        waiting.firstIndex(of: episode.id).map { $0 + 1 }
    }

    private var currentAllowCellular: Bool {
        context.map { AppSettings.current(in: $0).allowCellularDownloads } ?? true
    }

    private func forgetHeldState(for id: String) {
        heldProgress[id] = nil
        failureReasons[id] = nil
        discardResumeData(for: id)
    }

    // MARK: Resume data

    /// Under Caches: it is only ever an optimisation, and the system is free to
    /// clear it. The cost of losing it is a resume that starts from the top.
    nonisolated private static let resumeDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("DownloadResume", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    nonisolated private static func resumeURL(for id: String) -> URL {
        // Hashed because an episode's id can be a whole URL.
        let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return resumeDirectory.appendingPathComponent(digest)
    }

    private func storeResumeData(_ data: Data, for id: String) {
        try? data.write(to: Self.resumeURL(for: id), options: .atomic)
    }

    /// Reads the saved data and deletes it. Used once: if the resume fails, the
    /// next attempt starts clean instead of failing the same way again.
    private func takeResumeData(for id: String) -> Data? {
        let url = Self.resumeURL(for: id)
        defer { try? FileManager.default.removeItem(at: url) }
        return try? Data(contentsOf: url)
    }

    private func discardResumeData(for id: String) {
        try? FileManager.default.removeItem(at: Self.resumeURL(for: id))
    }

    /// Removes the audio file but keeps the episode and its playback position.
    func deleteFile(for episode: Episode) {
        if let name = episode.localFileName {
            FileStore.remove(fileNamed: name)
        }
        episode.localFileName = nil
        episode.downloadedAt = nil
        episode.fileSize = 0
        episode.downloadStatus = .none

        // Downloading is what put it on the shelf, so removing the download takes
        // it back off. An episode added deliberately keeps its place.
        if episode.addedByDownload {
            episode.addedAt = nil
            episode.addedByDownload = false
            if let context { EpisodeStateSync.record(episode, in: context) }
        }
        publish(nil, for: episode.id)
        active.remove(episode.id)
        forgetHeldState(for: episode.id)
        save(invalidating: episode.feedURL)
    }

    func cancelAll() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        active.removeAll()
        waiting.removeAll()
        progressBoxes.removeAll()
    }

    // MARK: Internals

    private func adoptExistingTasks() async {
        let existing = await session.allTasks
        for task in existing {
            guard let id = task.taskDescription, let download = task as? URLSessionDownloadTask else { continue }
            tasks[id] = download
            active.insert(id)
        }
        restartStranded()
    }

    /// Restarts transfers the library thinks are running that nothing is running.
    func restartStranded() {
        guard let context else { return }

        let inFlight = [DownloadStatus.queued.rawValue, DownloadStatus.downloading.rawValue]
        let descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { inFlight.contains($0.downloadStatusRaw) }
        )
        guard let episodes = try? context.fetch(descriptor) else { return }

        // Oldest first, so a relaunch resumes a backlog in the order it was published rather than
        // in whatever order the fetch happened to return.
        var stranded = episodes
            .filter { !active.contains($0.id) }
            .sorted { $0.publishedAt < $1.publishedAt }
        guard !stranded.isEmpty else { return }

        // Before restarting anything: a show that keeps two does not want ten old attempts brought
        // back to life only to be deleted again the moment they arrive.
        for feed in Set(stranded.map(\.feedURL)) {
            AutomationEngine.shared.trimStalledDownloads(forFeed: feed)
        }
        stranded = stranded.filter { $0.downloadStatus != .none }
        guard !stranded.isEmpty else { return }

        // Restarted under the rules that apply now, not the ones that applied when
        // it was queued: a transfer parked on cellular is not stranded, and
        // restarting it here would spend somebody's data plan for them.
        let allowCellular = AppSettings.current(in: context).allowCellularDownloads
        guard allowCellular || !AutomationEngine.shared.isOnExpensiveNetwork else { return }

#if DEBUG || PERF_LOGGING
        Diagnostics.log("restarting \(stranded.count) stranded download(s)")
#endif
        for episode in stranded {
            download(episode, allowCellular: allowCellular)
        }
    }

    /// Invalidates one show's counts, not the whole library's.
    private func save(invalidating feedURL: String? = nil) {
        try? context?.save()

        if let feedURL {
            LibraryMetrics.shared.invalidate(feedURL: feedURL)
        } else {
            LibraryMetrics.shared.invalidate()
        }
    }

    fileprivate func episode(withID id: String) -> Episode? {
        guard let context else { return nil }
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    fileprivate func handleProgress(id: String, taskIdentifier: Int, written: Int64, expected: Int64) {
        // Stale, not current: `allowOverCellular` cancels the running task and starts a fresh one
        // under the same episode id before the old one has finished unwinding, and the two now
        // share every dictionary keyed by that id.
        guard tasks[id]?.taskIdentifier == taskIdentifier else { return }
#if DEBUG || PERF_LOGGING
        progressCallbacks += 1
#endif
        // Once per transfer, not once per chunk. This used to run a SwiftData
        // fetch with a predicate on every callback — hundreds of queries a second
        // on the main actor across two downloads.
        if markedDownloading.insert(id).inserted,
           let episode = episode(withID: id), episode.downloadStatus != .downloading {
            episode.downloadStatus = .downloading
        }

        let fraction = expected > 0 ? Double(written) / Double(expected) : 0
        let now = CFAbsoluteTimeGetCurrent()

        // URLSession reports every chunk, and each publish invalidates every view showing a
        // progress bar.
        guard fraction >= 1 || now - (lastProgressPublish[id] ?? 0) >= 0.2 else { return }
        lastProgressPublish[id] = now

#if DEBUG || PERF_LOGGING
        progressPublishes += 1
        if progressPublishes % 25 == 0 {
            let hops = Self.hopCount.withLock { $0 }
            Diagnostics.log("download progress callbacks=\(progressCallbacks) hops=\(hops) published=\(progressPublishes)")
        }
#endif
        publish(DownloadProgress(fractionCompleted: fraction, bytesWritten: written, bytesExpected: expected), for: id)
    }

    fileprivate func handleFinished(id: String, taskIdentifier: Int, tempURL: URL, sourceURL: URL) {
        // A task superseded by a newer one under the same id can still finish after the id has
        // moved on, and its file is no more this episode's than a call that failed — see
        // `isSuperseded`.
        let owned = tasks[id] != nil
        guard !Self.isSuperseded(current: tasks[id]?.taskIdentifier, callback: taskIdentifier),
              let episode = episode(withID: id),
              owned || episode.downloadStatus != .none else {
            try? FileManager.default.removeItem(at: tempURL)
            return
        }

        let name = FileStore.fileName(for: id, sourceURL: sourceURL)
        let destination = FileStore.downloadsDirectory.appendingPathComponent(name)
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)
        } catch {
            episode.downloadStatus = .failed
            lastError = "Couldn't save \(episode.title): \(error.localizedDescription)"
            failureReasons[id] = "Couldn't save the file: \(error.localizedDescription)"
            finish(id: id)
            save(invalidating: episode.feedURL)
            return
        }

        episode.localFileName = name
        episode.fileSize = FileStore.size(ofFileNamed: name)
        // Measured now rather than when it is first played, so trimming is ready the moment the
        // episode is.
        Task.detached(priority: .utility) {
            _ = await SilenceMapStore.map(for: destination)
        }
        episode.downloadedAt = .now
        episode.downloadStatus = .downloaded
        // There's a local copy now, so any earlier chapter read — including one
        // that came back empty because the network was unavailable — should be
        // retried against the file rather than trusted.
        ChapterService.forget(episode)
        if episode.addedAt == nil {
            episode.addedAt = .now
            episode.addedByDownload = true
        }
        forgetHeldState(for: id)
        finish(id: id)
        save(invalidating: episode.feedURL)
    }

    fileprivate func handleFailure(id: String, taskIdentifier: Int, error: Error?) {
        // This is the guard that mattered in practice: `allowOverCellular` — the per-row "Download"
        // button on an episode parked for Wi-Fi — cancels the parked task and starts a new one
        // permitted over cellular, both under this episode's id.
        if Self.isSuperseded(current: tasks[id]?.taskIdentifier, callback: taskIdentifier) { return }
        if tasks[id] == nil {
            if (error as NSError?)?.code == NSURLErrorCancelled { return }
            if let episode = episode(withID: id), episode.downloadStatus == .none { return }
        }

        let episode = episode(withID: id)
        episode?.downloadStatus = .failed

        if let error, (error as NSError).code != NSURLErrorCancelled {
            // A host that only serves http, or a redirect chain with one insecure
            // hop, fails the upgraded request. Try the URL the feed actually gave
            // us before reporting anything — once per episode.
            let code = (error as NSError).code
            let insecureFailure = code == NSURLErrorAppTransportSecurityRequiresSecureConnection
                || code == NSURLErrorSecureConnectionFailed
                || code == NSURLErrorCannotConnectToHost

            if let episode, insecureFailure, episode.audioURL.hasPrefix("http://"),
               retriedInsecure.insert(episode.id).inserted {
                finish(id: id)
                download(episode, preferringSecure: false)
                return
            }

            // Named, because "the resource could not be loaded" tells you nothing
            // about which of your downloads it refers to.
            let reason = error.localizedDescription
            lastError = episode.map { "\($0.title): \(reason)" } ?? reason
            failureReasons[id] = reason
            // Whatever was saved for a resume is what just failed.
            discardResumeData(for: id)
        }
        finish(id: id)
        save(invalidating: episode?.feedURL)
    }

    private func finish(id: String) {
        tasks[id] = nil
        active.remove(id)
        publish(nil, for: id)
        markedDownloading.remove(id)
        lastProgressPublish[id] = nil

        // One out, one in. Every ending goes through here — finished, failed and
        // cancelled alike — so this is the only place the queue needs to advance.
        startNextWaiting()
    }

    /// Starts the next episode in line, if there is room and anything is waiting.
    private func startNextWaiting() {
        guard active.count < Self.maxConcurrent else { return }

        while let next = waiting.first {
            waiting.removeFirst()
            if startQueued(next) { return }
        }
    }

    /// Hands the whole line to the session, for when the app is leaving the
    /// screen. See the note on the cap in `download`.
    func releaseWaiting() {
        let line = waiting
        waiting.removeAll()
        for id in line { _ = startQueued(id) }
    }

    /// Starts one queued episode. False when there was nothing to start — it has
    /// since been downloaded, or has no usable address.
    private func startQueued(_ id: String) -> Bool {
        guard let episode = episode(withID: id),
              episode.downloadStatus != .downloaded,
              let raw = URL(string: episode.audioURL) else { return false }

        let allowCellular = context.map { AppSettings.current(in: $0).allowCellularDownloads } ?? true
        start(episode, url: raw.secured, allowCellular: allowCellular)
        return true
    }

    /// Whether a new transfer should join the in-app line rather than go
    /// straight to the session.
    nonisolated static func shouldHold(running: Int, limit: Int, appIsActive: Bool) -> Bool {
        appIsActive && running >= limit
    }

    /// Whether a callback belongs to a task that a newer one has replaced.
    nonisolated static func isSuperseded(current: Int?, callback: Int) -> Bool {
        guard let current else { return false }
        return current != callback
    }

    /// Whether this episode is queued behind others rather than stalled. The
    /// transfers list says different things about the two.
    func isWaiting(_ episode: Episode) -> Bool {
        waiting.contains(episode.id)
    }
}

// MARK: - URLSession delegate

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let id = downloadTask.taskDescription else { return }

        // Gate before hopping, not after.
        let percent = totalBytesExpectedToWrite > 0
            ? Int(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) * 100)
            : -1

        let changed = Self.progressGate.withLock { seen -> Bool in
            guard seen[id] != percent else { return false }
            seen[id] = percent
            return true
        }
        guard changed else { return }

#if DEBUG || PERF_LOGGING
        Self.hopCount.withLock { $0 += 1 }
#endif
        let taskIdentifier = downloadTask.taskIdentifier
        Task { @MainActor in
            self.handleProgress(id: id, taskIdentifier: taskIdentifier, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    /// Last whole percent handed to the main actor, per transfer. Touched from the
    /// URLSession delegate queue, so it needs its own lock rather than the actor.
    nonisolated private static let progressGate = OSAllocatedUnfairLock(initialState: [String: Int]())

#if DEBUG || PERF_LOGGING
    nonisolated static let hopCount = OSAllocatedUnfairLock(initialState: 0)
#endif

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let id = downloadTask.taskDescription,
              let sourceURL = downloadTask.originalRequest?.url else { return }
        let taskIdentifier = downloadTask.taskIdentifier

        // A download task reports a 403 or a 404 as a finished download whose "file" is the error
        // page.
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode,
           !(200..<300).contains(status) {
            try? FileManager.default.removeItem(at: location)
            let error = NSError(
                domain: "Eavesdrop.Download",
                code: status,
                userInfo: [NSLocalizedDescriptionKey: "The server answered \(status) instead of the audio."]
            )
            Task { @MainActor in self.handleFailure(id: id, taskIdentifier: taskIdentifier, error: error) }
            return
        }

        // The temp file is deleted the moment this method returns, so stage it
        // synchronously before hopping to the main actor.
        let staged = FileStore.downloadsDirectory
            .appendingPathComponent("incoming-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: staged)
        } catch {
            Task { @MainActor in self.handleFailure(id: id, taskIdentifier: taskIdentifier, error: error) }
            return
        }

        Task { @MainActor in
            self.handleFinished(id: id, taskIdentifier: taskIdentifier, tempURL: staged, sourceURL: sourceURL)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error, let id = task.taskDescription else { return }
        let taskIdentifier = task.taskIdentifier
        Task { @MainActor in self.handleFailure(id: id, taskIdentifier: taskIdentifier, error: error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            self.backgroundCompletionHandler?()
            self.backgroundCompletionHandler = nil
        }
    }
}
