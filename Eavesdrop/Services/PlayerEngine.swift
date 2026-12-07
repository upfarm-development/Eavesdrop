import AVFoundation
import MediaPlayer
import Observation
import SwiftData
import UIKit

/// The single audio pipeline: streaming or local playback, background audio,
/// lock-screen controls, intro/outro trimming and fine-grained speed control.
@MainActor
@Observable
final class PlayerEngine {
    static let shared = PlayerEngine()

    private(set) var currentEpisode: Episode?
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var duration: Double = 0
    private(set) var rate: Double = 1.0
    private(set) var upNext: [Episode] = []

    /// Bumped when playback is started deliberately — not when the queue moves on
    /// by itself. Something that opens the full player has to be able to tell
    /// those apart, or it would take over the screen mid-listen.
    private(set) var deliberateStarts = 0
    /// Chapters for the current episode, empty when the feed doesn't publish any.
    private(set) var chapters: [Chapter] = []
    private(set) var errorMessage: String?

    /// Whether the voice treatments can touch what is playing.
    private(set) var audioProcessing: AudioEnhancement.Availability = .available

    /// Bound directly to the scrubber, so it holds the user's value while dragging.
    var displayTime: Double = 0
    var isScrubbing = false {
        didSet { if !isScrubbing { commitScrub() } }
    }

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    /// How the player's clock relates to the episode's, while the item playing is one with its
    /// pauses shortened.
    @ObservationIgnored private var trimTimeline: TrimTimeline?
    /// Bumped whenever the episode or the setting changes, so a map that arrives
    /// late for an episode already gone is dropped rather than applied.
    @ObservationIgnored private var trimGeneration = 0
    /// What trimming has saved, counted as ticks cross cuts. `trimmedThisEpisode`
    /// is its published copy.
    @ObservationIgnored private var tally = TrimTally()
    /// How much of `trimmedThisEpisode` is already in the running total.
    @ObservationIgnored private var trimmedBanked: Double = 0
    /// The episode whose trimmed item would not play, so it is not tried again.
    @ObservationIgnored private var trimFailedFor: String?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var bufferObservation: NSKeyValueObservation?
    @ObservationIgnored private var rateObservation: NSKeyValueObservation?

    /// Whether audio is actually coming out, as distinct from `isPlaying`.
    @ObservationIgnored private var isRendering = false
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var settings: AppSettings?
    @ObservationIgnored private var effective: ResolvedSettings = .fallback
    @ObservationIgnored private var lastPersist: Date = .distantPast
    /// How often the position is written to the store while playing.
    private static let persistInterval: TimeInterval = 30
    /// The deferred write from `scheduleSave`, if one is waiting.
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var didConfigureSession = false
    /// When playback was last paused, so Smart Resume knows how long you were away.
    @ObservationIgnored private var pausedAt: Date?

    // MARK: Sleep timer
    private(set) var sleepTimer: SleepTimer?
    /// Seconds left on a countdown timer; nil for "end of episode" or when off.
    private(set) var sleepRemaining: TimeInterval?
    @ObservationIgnored private var sleepEndDate: Date?
    @ObservationIgnored private var sleepTicker: Timer?

    /// How far Smart Resume rewinds, and the shortest pause worth rewinding for —
    /// a quick pause/play tap shouldn't walk the episode backwards.
    private static let smartResumeRewind: Double = 5
    private static let smartResumeMinimumPause: TimeInterval = 3

    private init() {}

    func configure(context: ModelContext, settings: AppSettings) {
        self.context = context
        self.settings = settings
        setUpRemoteCommands()
        restoreLastEpisode()
        restoreQueue()
    }

    // MARK: - Derived state

    var hasEpisode: Bool { currentEpisode != nil }

    /// The app's own context, for the CarPlay scene to build its lists from.
    var carPlayContext: ModelContext? { context }

    /// Playback stops here rather than at the true end when an outro skip is set.
    var effectiveEnd: Double {
        guard duration > 0, effective.skipOutro > 0 else { return duration }
        return max(duration - Double(effective.skipOutro), 1)
    }

    var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(displayTime / duration, 0), 1)
    }

    var remainingText: String {
        // Counts to the real end of the file, not to where an outro trim stops it.
        return "-" + Episode.clockFormatter(remainingSeconds)
    }

    /// Wall-clock time left at the current speed — at 1.5× an hour of audio
    /// has forty minutes left, and that is the number anybody is asking for.
    var remainingSeconds: Double {
        // What is left to *play*, which is less than what is left of the episode
        // while its pauses are being taken out: the item's own clock knows.
        let remaining: Double
        if let trimTimeline {
            remaining = max(trimTimeline.playDuration - trimTimeline.playTime(forSource: displayTime), 0)
        } else {
            remaining = max(duration - displayTime, 0)
        }
        return rate > 0 ? remaining / rate : remaining
    }

    /// "mm:ss left" — the convention the dock and the Up Next card share,
    /// distinct from `remainingText`, which is the full player's countdown
    /// clock and keeps its minus sign.
    var timeLeftText: String { "\(Episode.clockFormatter(remainingSeconds)) left" }

    /// How close to a chapter's start counts as being in it.
    private static let chapterBoundaryGrace: Double = 0.1

    /// The chapter playback is inside, if any.
    var currentChapter: Chapter? {
        let time = displayTime + Self.chapterBoundaryGrace
        return chapters.first { $0.contains(time) } ?? chapters.last { $0.start <= time }
    }

    func isCurrent(_ episode: Episode) -> Bool {
        currentEpisode?.id == episode.id
    }

    func isPlaying(_ episode: Episode) -> Bool {
        isCurrent(episode) && isPlaying
    }

    // MARK: - Transport

    func play(_ episode: Episode, startingAt position: Double? = nil, isAdvancingQueue: Bool = false) {
        if isCurrent(episode), player != nil {
            resume()
            return
        }

        if !isAdvancingQueue { deliberateStarts += 1 }

        // Choosing a different show by hand retires the queue this app built for
        // the last one. Reaching the next episode *through* the queue does not.
        if !isAdvancingQueue,
           let previous = currentEpisode?.feedURL,
           previous != episode.feedURL {
            clearAutoQueue()
        }

        persistPosition(force: true)
        teardownObservers()
        // After the old episode's tally is banked, and only for a new episode:
        // starting the one already playing is a resume, not a fresh count.
        tally.reset()
        trimmedThisEpisode = 0
        trimmedBanked = 0
        guard let url = episode.playbackURL else {
            errorMessage = "This episode has no playable audio."
            return
        }

        // The old episode stops sounding now, not when the new one has been built,
        // and is let go: building a trimmed item is a wait, and a tap on play in
        // it must start this episode again rather than resume the last one.
        player?.pause()
        player = nil

        // An episode stops being "up next" the moment it is the one playing, however it got picked
        // — not only when it was reached by working through the queue.
        if episode.isInQueue {
            upNext.removeAll { $0.id == episode.id }
            episode.isInQueue = false
            episode.queuedAutomatically = false
            persistQueueOrder()
        }

        currentEpisode = episode
        chapters = []
        // A second network fetch, so it trails playback rather than delaying it.
        Task { @MainActor [weak self] in
            let loaded = await ChapterService.chapters(for: episode)
            guard let self, self.currentEpisode?.id == episode.id else { return }
            self.chapters = loaded
        }
        effective = resolvedSettings(for: episode)
        rate = Tuning.clampSpeed(effective.playbackSpeed)
        errorMessage = nil

        // Everything the screen draws from is settled here, synchronously, so a
        // player opening on play has its episode, its length and its position the
        // moment it appears.
        duration = episode.duration
        let resumeAt = position ?? startPosition(for: episode)
        // Reported as starting at 00:00 with a 30 second intro trim set, and the
        // code path reads correctly — so the answer is in which of these three
        // was not what the listener thought.
        Diagnostics.log(
            "start \(episode.title): intro=\(effective.skipIntro)s"
            + " stored=\(Int(episode.playbackPosition))s played=\(episode.isPlayed)"
            + " -> resumeAt=\(Int(resumeAt))s"
        )
        displayTime = resumeAt
        isBuffering = true

        // The audio pipeline waits a turn.
        startGeneration += 1
        let generation = startGeneration
        Task { @MainActor [weak self] in
            guard let self, self.startGeneration == generation else { return }
            await self.startAudio(for: episode, url: url, resumeAt: resumeAt, generation: generation)
        }

        episode.lastPlayedAt = .now
        // Where in this show the listener is, recorded on the show itself so
        // Continue Listening can rank and resume without reading episode rows.
        if let podcast = podcast(for: episode) {
            podcast.lastPlayedAt = .now
            podcast.lastPlayedPublishedAt = episode.publishedAt
        }
        if episode.addedAt == nil {
            episode.addedAt = .now
            episode.addedByPlay = true
        }
        persistPosition(force: true)
        UserDefaults.standard.set(episode.id, forKey: Self.lastEpisodeKey)
    }

    /// Counts starts, so a pipeline about to be built for an episode nobody is
    /// waiting for any more is abandoned instead. Tapping two episodes quickly
    /// would otherwise leave the first one's player attached behind the second.
    private var startGeneration = 0

    /// Session, asset, player, observers — the expensive half of starting.
    private func startAudio(for episode: Episode, url: URL, resumeAt: Double, generation: Int) async {
        activateSession()

        var trimmed: TrimmedItemBuilder.Trimmed?
        if effective.trimSilence, url.isFileURL, trimFailedFor != episode.id,
           let map = SilenceMapStore.read(for: url) {
            trimmed = await buildTrimmedItem(fileAt: url, map: map)
            // Something else was started, or this was stopped, while it was built.
            guard startGeneration == generation else { return }
            // Not tried again for this episode if it could not be made once.
            if trimmed == nil { trimFailedFor = episode.id }
        }

        // The voice treatments are told before anything can be heard, and the
        // format cleared so the previous episode's answer cannot stand in.
        AudioEnhancement.resetFormat()
        AudioEnhancement.setEnhancement(effective.voiceEnhancement)
        AudioEnhancement.setLevelling(effective.voiceLevelling)

        let item: AVPlayerItem
        if let trimmed {
            item = trimmed.item
            trimTimeline = trimmed.timeline
            audioProcessing = trimmed.availability
        } else {
            item = makePlainItem(for: url, episodeID: episode.id)
            trimTimeline = nil
            audioProcessing = .available
        }
        tally.land(atPlay: 0, in: nil)

        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = true
        newPlayer.defaultRate = Float(rate)
        player = newPlayer

        observe(item: item, player: newPlayer)

        if resumeAt > 0 {
            seek(to: resumeAt) { [weak self] in self?.beginPlayback() }
        } else {
            beginPlayback()
        }

        // Wanted and not there yet: measure it, and swap when it is.
        applyTrimming()
    }

    /// An item for the file as it is, with the voice treatments attached once the track list is
    /// known.
    private func makePlainItem(for url: URL, episodeID: String) -> AVPlayerItem {
        let asset = PreciseAsset.make(url: url)
        let item = AVPlayerItem(asset: asset)
        // Stated rather than inherited. It is already the default on this
        // deployment target, but it decides whether playing faster stretches the
        // audio or throws samples away, and the listener's own speed leans on it.
        item.audioTimePitchAlgorithm = .timeDomain

        // Attached after the fact: the track list is only knowable
        // asynchronously, and an episode should start playing rather than wait
        // on it.
        Task { @MainActor [weak self] in
            let result = await AudioEnhancement.makeMix(for: asset)
            guard let self, self.currentEpisode?.id == episodeID else { return }
            self.audioProcessing = result.availability
            guard let mix = result.mix else { return }
            item.audioMix = mix
            AudioEnhancement.log("mix attached")
        }
        return item
    }

    /// The trimmed item for a file, or nil if it could not be made — in which case
    /// the plain one plays and nothing is lost but the saving.
    private func buildTrimmedItem(fileAt url: URL, map: SilenceMap) async -> TrimmedItemBuilder.Trimmed? {
#if DEBUG || PERF_LOGGING
        let began = CFAbsoluteTimeGetCurrent()
#endif
        do {
            let built = try await TrimmedItemBuilder.build(fileAt: url, map: map)
#if DEBUG || PERF_LOGGING
            Diagnostics.log(String(
                format: "trim: built %d segments in %.0fms, %.1fs of %.1fs removed (map %.3fs)",
                built.timeline.segments.count,
                (CFAbsoluteTimeGetCurrent() - began) * 1000,
                built.timeline.removed, built.timeline.sourceDuration, map.duration
            ))
#endif
            return built
        } catch {
            Diagnostics.log("trim: could not build the trimmed item — \(error)")
            return nil
        }
    }

    private func beginPlayback() {
#if DEBUG || PERF_LOGGING
        let playBegan = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - playBegan) * 1000
            if ms > 2 {
                Diagnostics.log(String(format: "beginPlayback: %.0fms", ms))
            }
        }
#endif
        player?.playImmediately(atRate: Float(rate))
        isPlaying = true
        updateNowPlaying()
    }

    func resume() {
#if DEBUG || PERF_LOGGING
        // The half of play/pause that is still not smooth on a phone. Pausing
        // was the save, and that is fixed; this is the other direction, where
        // everything expensive is audio work the simulator only pretends to do.
        let resumeBegan = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - resumeBegan) * 1000
            if ms > 4 {
                Diagnostics.log(String(format: "resume: %.0fms before returning to the run loop", ms))
            }
        }
#endif
        // After a relaunch the bar is restored from disk but no AVPlayer exists yet,
        // so build one at the stored position rather than silently doing nothing.
        guard player != nil else {
            if let episode = currentEpisode {
                play(episode, startingAt: displayTime)
            }
            return
        }
        activateSession()

        let rewind = smartResumeRewind()
        pausedAt = nil

        if rewind > 0 {
            seek(to: max(displayTime - rewind, 0)) { [weak self] in
                self?.beginPlayback()
            }
        } else {
            beginPlayback()
        }
    }

    /// Seconds to step back before resuming, or 0 when Smart Resume doesn't apply.
    private func smartResumeRewind() -> Double {
        guard settings?.smartResumeEnabled ?? false, let pausedAt else { return 0 }
        guard Date.now.timeIntervalSince(pausedAt) >= Self.smartResumeMinimumPause else { return 0 }
        return min(Self.smartResumeRewind, displayTime)
    }

    func pause() {
#if DEBUG || PERF_LOGGING
        // Kept alongside `resume`'s, so the two directions can be read against
        // each other — this is the one 304 was meant to have quietened.
        let pauseBegan = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - pauseBegan) * 1000
            if ms > 4 {
                Diagnostics.log(String(format: "pause: %.0fms before returning to the run loop", ms))
            }
        }
#endif
        player?.pause()
        isPlaying = false
        pausedAt = .now
        persistPosition(force: true)
        updateNowPlaying()
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func stop() {
        // An episode still being built when this is called is no longer wanted.
        startGeneration += 1
        persistPosition(force: true)
        flushPendingSave()
        teardownObservers()
        player?.pause()
        player = nil
        currentEpisode = nil
        isPlaying = false
        pausedAt = nil
        displayTime = 0
        duration = 0
        setSleepTimer(nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        UserDefaults.standard.removeObject(forKey: Self.lastEpisodeKey)
    }

    /// Full reset: stop, drop the queue, and return to the Nothing Playing state.
    func stopAndClearQueue() {
        for episode in upNext {
            episode.isInQueue = false
        }
        upNext.removeAll()
        stop()
        try? context?.save()
    }

    // MARK: - Seeking

    /// Seeks in flight, counted rather than flagged.
    private var seekGeneration = 0
    private var isSeeking = false

    func seek(to seconds: Double, completion: (() -> Void)? = nil) {
        guard let player else { return }
        let target = min(max(seconds, 0), duration > 0 ? duration : seconds)
        displayTime = target

        seekGeneration += 1
        let generation = seekGeneration
        isSeeking = true

        // The item's own clock, which is not the episode's once its pauses have
        // been shortened: a moment inside one lands at the join.
        let playTarget = trimTimeline?.playTime(forSource: target) ?? target
        let time = CMTime(seconds: playTarget, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            Task { @MainActor in
                // Only the newest seek reopens the gate. An older one landing
                // late would otherwise let a tick through carrying the position
                // this seek was meant to leave behind.
                if generation == self.seekGeneration {
                    self.isSeeking = false
                    // A jump across a cut is not time saved: counting carries on
                    // from where playback landed.
                    self.tally.land(atPlay: playTarget, in: self.trimTimeline)
                }
                self.updateNowPlaying()
                completion?()
            }
        }
    }

    func skipForward() {
        let interval = Double(settings?.skipForwardInterval ?? 30)
        seek(to: displayTime + interval)
    }

    func skipBackward() {
        let interval = Double(settings?.skipBackInterval ?? 15)
        seek(to: displayTime - interval)
    }

    private func commitScrub() {
        seek(to: displayTime)
    }

    // MARK: - Speed

    func setRate(_ newRate: Double, persistToPodcast: Bool = true) {
        let clamped = Tuning.clampSpeed(newRate)
        rate = clamped
        player?.defaultRate = Float(clamped)
        if isPlaying { player?.rate = Float(clamped) }
        effective.playbackSpeed = clamped

        if persistToPodcast, let episode = currentEpisode, let podcast = podcast(for: episode) {
            // Always an override, never the global.
            podcast.overridePlaybackSpeed = clamped
            try? context?.save()
        }
        updateNowPlaying()
    }

    /// Whether voice enhancement is on for what is playing.
    var voiceEnhancement: AudioLevel { effective.voiceEnhancement }
    var voiceLevelling: AudioLevel { effective.voiceLevelling }

    /// Turn voice enhancement on or off for the show that is playing.
    func setVoiceEnhancement(_ level: AudioLevel) {
        effective.voiceEnhancement = level
        AudioEnhancement.setEnhancement(level)

        guard let episode = currentEpisode, let podcast = podcast(for: episode) else { return }
        podcast.overrideVoiceEnhancement = level.isOn
        if level.isOn { podcast.overrideVoiceEnhancementStrength = level.rawValue }
        try? context?.save()
    }

    /// The leveller, on the same terms as enhancement above: next buffer, and
    /// remembered against the show rather than globally. A conversation with one
    /// distant guest says nothing about the next show in the library.
    func setVoiceLevelling(_ level: AudioLevel) {
        effective.voiceLevelling = level
        AudioEnhancement.setLevelling(level)

        guard let episode = currentEpisode, let podcast = podcast(for: episode) else { return }
        podcast.overrideVoiceLevelling = level.isOn
        if level.isOn { podcast.overrideVoiceLevellingStrength = level.rawValue }
        try? context?.save()
    }

    // MARK: - Trimming silence

    var trimSilence: Bool { effective.trimSilence }

    /// Seconds saved on the episode playing now.
    private(set) var trimmedThisEpisode: Double = 0

    /// Whether the pauses of the episode playing are still being measured, with the whole episode
    /// playing in the meantime.
    private(set) var isMeasuringPauses = false

    /// Turn Trim Silence on or off for the show that is playing.
    func setTrimSilence(_ on: Bool) {
        effective.trimSilence = on
        // Asking again is a reason to try again, if it failed before.
        if on { trimFailedFor = nil }
        applyTrimming()

        guard let episode = currentEpisode, let podcast = podcast(for: episode) else { return }
        podcast.overrideTrimSilence = on
        try? context?.save()
    }

    /// Makes the item playing match the setting.
    private func applyTrimming() {
        // Anything still in flight for the old state is now stale.
        trimGeneration += 1
        let generation = trimGeneration
        isMeasuringPauses = false

        guard let episode = currentEpisode, player != nil else { return }

        guard effective.trimSilence else {
            if trimTimeline != nil { swapToPlainItem(of: episode) }
            return
        }

        // Already trimmed; or a stream; or an episode whose trimmed item would not
        // play, which is not tried again.
        guard trimTimeline == nil, trimFailedFor != episode.id,
              let url = episode.localFileURL else { return }

        isMeasuringPauses = true
        Task { @MainActor [weak self] in
            // Reads the map, or measures the file if it has none. The slow half,
            // and off the main thread.
            let map = await SilenceMapStore.map(for: url)
            guard let self, generation == self.trimGeneration else { return }
            guard let map, let trimmed = await self.buildTrimmedItem(fileAt: url, map: map) else {
                if map != nil { self.trimFailedFor = episode.id }
                self.isMeasuringPauses = false
                return
            }
            // After both waits: a toggle, a seek into another episode or a stop
            // since would have moved the generation on.
            guard generation == self.trimGeneration, self.currentEpisode?.id == episode.id else { return }
            self.replaceItem(
                with: trimmed.item, timeline: trimmed.timeline, availability: trimmed.availability
            )
            self.isMeasuringPauses = false
        }
    }

    /// Back to the whole file, from a trimmed item.
    private func swapToPlainItem(of episode: Episode, resumingAt position: Double? = nil) {
        guard let url = episode.playbackURL else { return }
        replaceItem(
            with: makePlainItem(for: url, episodeID: episode.id),
            timeline: nil, availability: .available, resumingAt: position
        )
    }

    /// Puts a different item in the player and picks up where it was, in the
    /// episode's seconds. The same player, so the rate and the observers on it
    /// survive; the observers on the item are moved to the new one.
    private func replaceItem(
        with item: AVPlayerItem,
        timeline: TrimTimeline?,
        availability: AudioEnhancement.Availability,
        resumingAt position: Double? = nil
    ) {
        guard let player else { return }
        let resumeAt = position ?? currentSourcePosition()
        bankTrimmedTime()

        // Paused for the swap.
        player.pause()
        unobserveItem()
        AudioEnhancement.resetFormat()
        trimTimeline = timeline
        audioProcessing = availability
        tally.land(atPlay: 0, in: nil)
        player.replaceCurrentItem(with: item)
        observeItem(item)

        // `seek` holds the clock's ticks until it lands, so nothing reads the new
        // item's first moments through the old item's timeline.
        seek(to: resumeAt) { [weak self] in
            guard let self, self.isPlaying else { return }
            self.beginPlayback()
        }
    }

    /// Where playback is, in the episode's seconds.
    private func currentSourcePosition() -> Double {
        guard !isScrubbing, !isSeeking, let player else { return displayTime }
        let playTime = player.currentTime().seconds
        guard playTime.isFinite else { return displayTime }
        return trimTimeline?.sourceTime(forPlay: playTime) ?? playTime
    }

    /// Banks what the current episode saved into the running total.
    private func bankTrimmedTime() {
        let unbanked = trimmedThisEpisode - trimmedBanked
        guard unbanked > 0, let settings else { return }
        settings.secondsTrimmed += unbanked
        trimmedBanked = trimmedThisEpisode
    }

    /// The trim in force for what is playing, as the player's own sheet shows it.
    var trim: (intro: Int, outro: Int) { (effective.skipIntro, effective.skipOutro) }

    /// Set the trim for the show that is playing.
    func setTrim(intro: Int, outro: Int) {
        let newIntro = Tuning.clampSkip(intro)
        let newOutro = Tuning.clampSkip(outro)
        effective.skipIntro = newIntro
        effective.skipOutro = newOutro

        guard let episode = currentEpisode, let podcast = podcast(for: episode) else { return }
        podcast.overrideSkipIntro = newIntro
        podcast.overrideSkipOutro = newOutro
        try? context?.save()
    }

    func nudgeRate(by delta: Double) {
        setRate(rate + delta)
    }

    // MARK: - Sleep timer

    func setSleepTimer(_ timer: SleepTimer?) {
        sleepTicker?.invalidate()
        sleepTicker = nil
        sleepTimer = timer

        switch timer {
        case .minutes(let count):
            let deadline = Date.now.addingTimeInterval(Double(count) * 60)
            sleepEndDate = deadline
            sleepRemaining = deadline.timeIntervalSinceNow
            // A wall-clock ticker rather than the playback tick, so the countdown
            // keeps running while paused and still fires on time.
            sleepTicker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in self.tickSleepTimer() }
            }
        case .endOfEpisode:
            sleepEndDate = nil
            sleepRemaining = nil
        case nil:
            sleepEndDate = nil
            sleepRemaining = nil
        }
    }

    /// Adds time to a running countdown, or starts a fresh one.
    func extendSleepTimer(byMinutes minutes: Int) {
        guard let sleepEndDate else {
            setSleepTimer(.minutes(minutes))
            return
        }
        let extended = sleepEndDate.addingTimeInterval(Double(minutes) * 60)
        let total = Int((extended.timeIntervalSinceNow / 60).rounded(.up))
        setSleepTimer(.minutes(max(total, 1)))
    }

    private func tickSleepTimer() {
        guard let sleepEndDate else { return }
        let remaining = sleepEndDate.timeIntervalSinceNow
        sleepRemaining = max(remaining, 0)
        if remaining <= 0 {
            pause()
            setSleepTimer(nil)
        }
    }

    var sleepRemainingText: String? {
        switch sleepTimer {
        case .minutes:
            guard let sleepRemaining else { return nil }
            return Episode.clockFormatter(sleepRemaining)
        case .endOfEpisode:
            return "End"
        case nil:
            return nil
        }
    }

    // MARK: - Queue

    /// Mirrors listening into the synced record.
    func podcast(for episode: Episode) -> Podcast? {
        guard let context else { return nil }
        let feed = episode.feedURL
        var descriptor = FetchDescriptor<Podcast>(predicate: #Predicate { $0.feedURL == feed })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func recordState(of episode: Episode) {
        guard let context else { return }
        EpisodeStateSync.record(episode, in: context)
    }

    /// How many episodes follow into the queue when a show is resumed from a card rather than from
    /// its own page.
    private static let queueDepthFromShelf = 5

    /// Plays an episode and lines up what follows it on its show's shelf.
    func playFollowingShelf(_ episode: Episode) {
        play(episode)

        guard let context else { return }
        // Playing sets `addedAt` if it was unset, so by here the episode is on its
        // own shelf and can be found in the list below.
        let bounds = Episode.identityRange(feedURL: episode.feedURL)
        let lower = bounds.lower
        let upper = bounds.upper
        let downloaded = DownloadStatus.downloaded.rawValue
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate<Episode> { item in
            item.id >= lower && item.id < upper
                && (item.downloadStatusRaw == downloaded
                    || item.addedAt != nil
                    || item.isInQueue)
        })

        let shelf = ((try? context.fetch(descriptor)) ?? [])
            .sorted(by: resolvedSettings(for: episode).localSort)
        // Not found, or nothing after it: leave the queue exactly as it is. An
        // empty `setUpNext` would drop what the last show queued, and starting an
        // episode is no reason to throw that away.
        guard let index = shelf.firstIndex(where: { $0.id == episode.id }) else { return }
        let following = shelf[shelf.index(after: index)...].prefix(Self.queueDepthFromShelf)
        guard !following.isEmpty else { return }
        setUpNext(Array(following))
    }

    func setUpNext(_ episodes: [Episode]) {
        let queued = episodes.filter { $0.id != currentEpisode?.id }
        // What survives: whatever the listener queued by hand, which keeps its
        // place at the back rather than being replaced by the new list.
        let incoming = Set(queued.map(\.id))
        let deliberate = upNext.filter { !$0.queuedAutomatically && !incoming.contains($0.id) }
        // The app's earlier suggestions that this list does not repeat leave the
        // queue. They used to be dropped from the array and left flagged queued,
        // which kept them on the shelf and brought them back after a relaunch.
        for old in upNext where old.queuedAutomatically && !incoming.contains(old.id) {
            leaveQueue(old)
        }
        applyQueue(queued + deliberate)
        for episode in upNext where !episode.isInQueue {
            episode.isInQueue = true
            episode.queuedAutomatically = true
        }
        persistQueueOrder()
    }

    /// Drops the app's own suggestions and keeps anything chosen by hand.
    func clearAutoQueue() {
        upNext.removeAll { episode in
            guard episode.queuedAutomatically else { return false }
            leaveQueue(episode)
            return true
        }
        try? context?.save()
    }

    private func leaveQueue(_ episode: Episode) {
        episode.isInQueue = false
        episode.queueOrder = 0
        episode.queuedAutomatically = false
    }

    /// Rebuilds the queue from what was persisted.
    private func applyQueue(_ episodes: [Episode]) {
        var seen = Set<String>()
        upNext = episodes.filter { episode in
            episode.id != currentEpisode?.id && seen.insert(episode.id).inserted
        }
    }

    private func restoreQueue() {
        guard let context else { return }
        var descriptor = FetchDescriptor<Episode>(
            predicate: #Predicate { $0.isInQueue },
            sortBy: [SortDescriptor(\.queueOrder)]
        )
        descriptor.fetchLimit = 200
        applyQueue((try? context.fetch(descriptor)) ?? [])
    }

    /// Writes the order back, so the queue survives a relaunch in the order it was
    /// left in rather than in whatever order the database returns.
    private func persistQueueOrder() {
        for (index, episode) in upNext.enumerated() where episode.queueOrder != index {
            episode.queueOrder = index
        }
        try? context?.save()
    }

    func enqueue(_ episode: Episode, next: Bool = false) {
        guard episode.id != currentEpisode?.id else { return }
        upNext.removeAll { $0.id == episode.id }
        if next {
            upNext.insert(episode, at: 0)
        } else {
            upNext.append(episode)
        }
        episode.isInQueue = true
        if episode.addedAt == nil { episode.addedAt = .now }
        // Chosen by hand from here on, even if the app had suggested it first.
        episode.queuedAutomatically = false
        episode.addedByPlay = false
        recordState(of: episode)
        persistQueueOrder()
    }

    /// Adopts an order decided elsewhere.
    func setQueueOrder(_ episodes: [Episode]) {
        applyQueue(episodes)
        for episode in upNext where !episode.isInQueue {
            episode.isInQueue = true
            episode.queuedAutomatically = false
        }
        persistQueueOrder()
    }

    func removeFromQueue(_ episode: Episode) {
        upNext.removeAll { $0.id == episode.id }
        leaveQueue(episode)
        persistQueueOrder()
    }

    /// Everything waiting, in one pass — what "Clear" on the queue does.
    func clearQueue() {
        guard !upNext.isEmpty else { return }
        let leaving = upNext
        upNext.removeAll()
        for episode in leaving { leaveQueue(episode) }
        persistQueueOrder()
    }

    /// Everything from one feed, in a single pass.
    func removeFromQueue(feedURL: String) {
        let leaving = upNext.filter { $0.feedURL == feedURL }
        guard !leaving.isEmpty else { return }

        upNext.removeAll { $0.feedURL == feedURL }
        for episode in leaving { leaveQueue(episode) }
        persistQueueOrder()
    }

    func playNextInQueue() {
        guard !upNext.isEmpty else {
            pause()
            return
        }
        let next = upNext.removeFirst()
        leaveQueue(next)
        // Advancing through the queue is not "starting a different show", so the
        // rest of it stays put however many podcasts it spans.
        play(next, isAdvancingQueue: true)
    }

    // MARK: - Completion

    private func finishCurrentEpisode() {
        guard let episode = currentEpisode else { return }
        episode.markPlayed(true)
        recordState(of: episode)
        episode.isInQueue = false
        try? context?.save()
        LibraryMetrics.shared.invalidate()

        AutomationEngine.shared.episodeDidFinish(episode, context: context)

        // "Sleep at end of episode" means stop here rather than rolling on.
        if sleepTimer == .endOfEpisode {
            setSleepTimer(nil)
            pause()
            seek(to: 0)
            return
        }

        if settings?.continuousPlayback ?? true, !upNext.isEmpty {
            playNextInQueue()
        } else {
            // Cleared, not rewound.
            stop()
        }
    }

    // MARK: - Position bookkeeping

    private func startPosition(for episode: Episode) -> Double {
        // A finished episode restarts; a part-played one resumes; a fresh one honours skip-intro.
        if episode.isPlayed { return 0 }
        if episode.playbackPosition > 5 { return episode.playbackPosition }
        return Double(effective.skipIntro)
    }

    /// Writes the position now, whatever the interval says.
    func bankPosition() {
        // The tally too: an episode left playing in the background may never reach
        // a stop, and what it has saved so far is otherwise lost with the app.
        bankTrimmedTime()
        persistPosition(force: true)
        // Straight to disk. This is called as the app leaves, where there may be
        // no next run loop to finish a deferred write on.
        flushPendingSave()
    }

    private func persistPosition(force: Bool = false) {
        guard let episode = currentEpisode else { return }
        guard force || Date.now.timeIntervalSince(lastPersist) > Self.persistInterval else { return }
        lastPersist = .now
        episode.playbackPosition = displayTime
        if duration > 0 { episode.duration = max(episode.duration, duration) }
        scheduleSave()
    }

    /// Writes the pending position, off the frame that asked for it.
    private func scheduleSave() {
        guard pendingSave == nil else { return }
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            self.pendingSave = nil
            try? self.context?.save()
        }
    }

    /// Writes anything `scheduleSave` is still holding, now.
    private func flushPendingSave() {
        pendingSave?.cancel()
        pendingSave = nil
        try? context?.save()
    }

    /// Re-reads the rules in force for the episode playing now.
    func refreshEffectiveSettings() {
        guard let episode = currentEpisode else { return }
        let resolved = resolvedSettings(for: episode)
        let trimChanged = resolved.trimSilence != effective.trimSilence
        // Speed is deliberately not applied from here: `rate` is the listener's
        // own control, `setRate` is how it moves, and reaching in from a settings
        // screen would change what somebody is listening to under them.
        effective = resolved
        AudioEnhancement.setEnhancement(resolved.voiceEnhancement)
        AudioEnhancement.setLevelling(resolved.voiceLevelling)
        if trimChanged { applyTrimming() }
    }

    private func resolvedSettings(for episode: Episode) -> ResolvedSettings {
        guard let settings else { return .fallback }
        guard let podcast = podcast(for: episode) else { return settings.defaults }
        return podcast.settings(global: settings)
    }

    private func restoreLastEpisode() {
        guard let context,
              let id = UserDefaults.standard.string(forKey: Self.lastEpisodeKey) else { return }
        let descriptor = FetchDescriptor<Episode>(predicate: #Predicate { $0.id == id })
        guard let episode = try? context.fetch(descriptor).first else { return }

        // Restore the bar without touching the audio session — playback stays paused.
        currentEpisode = episode
        chapters = []
        // A second network fetch, so it trails playback rather than delaying it.
        Task { @MainActor [weak self] in
            let loaded = await ChapterService.chapters(for: episode)
            guard let self, self.currentEpisode?.id == episode.id else { return }
            self.chapters = loaded
        }
        effective = resolvedSettings(for: episode)
        rate = Tuning.clampSpeed(effective.playbackSpeed)
        duration = episode.duration
        displayTime = episode.playbackPosition
    }

    private static let lastEpisodeKey = "player.lastEpisodeID"

    // MARK: - AVPlayer plumbing

    private func activateSession() {
#if DEBUG || PERF_LOGGING
        // `setActive` is a round trip to mediaserverd on a device and very
        // nearly free on the simulator, which is why this is measured here
        // rather than guessed at from a profile taken on a Mac.
        let sessionBegan = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - sessionBegan) * 1000
            if ms > 2 {
                Diagnostics.log(String(format: "audio session: setActive took %.0fms", ms))
            }
        }
#endif
        guard !didConfigureSession else {
            try? AVAudioSession.sharedInstance().setActive(true)
            return
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
        try? session.setActive(true)
        didConfigureSession = true

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            // Notification isn't Sendable, so read what's needed before hopping.
            let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in
                self.handleInterruption(rawType: rawType, rawOptions: rawOptions)
            }
        }
    }

    private func handleInterruption(rawType: UInt?, rawOptions: UInt?) {
        guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            pause()
        case .ended:
            if AVAudioSession.InterruptionOptions(rawValue: rawOptions ?? 0).contains(.shouldResume) {
                resume()
            }
        @unknown default:
            break
        }
    }

    /// Everything watched for a new item in a new player.
    private func observe(item: AVPlayerItem, player: AVPlayer) {
        // A seek outstanding against the item being replaced will never be the
        // newest one again, and leaving the gate shut would freeze the progress
        // bar for the whole of the next episode.
        isSeeking = false
        seekGeneration += 1

        // The player's clock is the item's, not the episode's: `tick` converts.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            Task { @MainActor in self.tick(seconds) }
        }

        // The player's own answer about whether sound is coming out. `.playing` is
        // the only status that means it; `.waitingToPlayAtSpecifiedRate` is a
        // stream that has been asked to play and is still filling its buffer.
        rateObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) { [weak self] player, _ in
            guard let self else { return }
            let rendering = player.timeControlStatus == .playing
            let waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            Task { @MainActor in self.applyRendering(rendering, waiting: waiting) }
        }

        observeItem(item)
    }

    /// What is watched on one item, and so what moves when the item is swapped.
    private func observeItem(_ item: AVPlayerItem) {
        // AVPlayerItem isn't Sendable either, so each observer reduces it to plain
        // values before crossing to the main actor.
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard let self else { return }
            let status = item.status
            let failure = item.error?.localizedDescription
            let seconds = item.duration.seconds
            Task { @MainActor in
                self.applyItemStatus(status, failure: failure, duration: seconds)
            }
        }

        bufferObservation = item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] item, _ in
            guard let self else { return }
            let keepUp = item.isPlaybackLikelyToKeepUp
            Task { @MainActor in self.isBuffering = !keepUp }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.finishCurrentEpisode() }
        }
    }

    private func unobserveItem() {
        statusObservation?.invalidate()
        statusObservation = nil
        bufferObservation?.invalidate()
        bufferObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
    }

    /// Takes the player's own view of whether it is making sound.
    private func applyRendering(_ rendering: Bool, waiting: Bool) {
        let changed = isRendering != rendering
        isRendering = rendering
        // Buffering is "asked to play and not playing", which is more honest than
        // the item's keep-up flag alone: that stays true through a stall the player
        // has already given up on.
        if waiting { isBuffering = true } else if rendering { isBuffering = false }
        if changed { updateNowPlayingElapsed() }
    }

    private func applyItemStatus(_ status: AVPlayerItem.Status, failure: String?, duration seconds: Double) {
        switch status {
        case .failed:
            // A trimmed item that will not play is no reason to give up on the
            // episode: the file is still there. Fall back to it, where it was, and
            // do not try the trimmed one again for this episode.
            if trimTimeline != nil, let episode = currentEpisode {
                Diagnostics.log("trim: the trimmed item failed (\(failure ?? "no reason given")), playing the whole file")
                trimFailedFor = episode.id
                trimGeneration += 1
                isMeasuringPauses = false
                swapToPlainItem(of: episode, resumingAt: displayTime)
                return
            }
            errorMessage = failure ?? "Playback failed."
            isPlaying = false
        case .readyToPlay:
            // The episode's length, not the item's: a trimmed item is shorter, and
            // the chapters, the scrubber and the outro skip are all in the
            // episode's own seconds.
            let known = trimTimeline?.sourceDuration ?? seconds
            if known.isFinite, known > 0 {
                duration = known
                currentEpisode?.duration = known
            }
            updateNowPlaying()
        default:
            break
        }
    }

    /// `playTime` is the player's clock, which is the item's — the episode's own
    /// only while nothing has been taken out of it.
    private func tick(_ playTime: Double) {
        // Held off while a seek is travelling, not merely while a finger is down.
        guard playTime.isFinite, !isScrubbing, !isSeeking else { return }
        // From here on everything is the episode's own seconds. The lock screen's
        // bar is refreshed below on every tick, so it follows the episode's clock
        // across a cut rather than drifting until the next one.
        let seconds = trimTimeline?.sourceTime(forPlay: playTime) ?? playTime
        if let trimTimeline, tally.advance(toPlay: playTime, in: trimTimeline, rate: rate) {
            trimmedThisEpisode = tally.saved
        }
        displayTime = seconds

        if duration > 0 {
            // Honour the outro skip and the "played" threshold before the file ends.
            let threshold = settings?.markPlayedThreshold ?? 0.95
            let reachedOutro = effective.skipOutro > 0 && seconds >= effectiveEnd
            let reachedThreshold = seconds >= duration * threshold && seconds >= duration - 5
            if reachedOutro || reachedThreshold {
                finishCurrentEpisode()
                return
            }
        }

        persistPosition()
        updateNowPlayingElapsed()
    }

    private func teardownObservers() {
        // Before the observer goes: whatever this episode saved is banked.
        bankTrimmedTime()
        trimGeneration += 1
        isMeasuringPauses = false
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        unobserveItem()
        rateObservation?.invalidate()
        rateObservation = nil
        isRendering = false
        trimTimeline = nil
    }

    // MARK: - Now Playing / remote controls

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNextInQueue() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.seek(to: 0) }
            return .success
        }

        applySkipIntervals()
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipForward() }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipBackward() }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: event.positionTime) }
            return .success
        }

        center.changePlaybackRateCommand.supportedPlaybackRates = Tuning.speedPresets.map(NSNumber.init)
        center.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.setRate(Double(event.playbackRate)) }
            return .success
        }
    }

    /// Tells the lock screen how far its skip buttons jump.
    private func applySkipIntervals() {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: settings?.skipForwardInterval ?? 30)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: settings?.skipBackInterval ?? 15)]
    }

    private func updateNowPlaying() {
#if DEBUG || PERF_LOGGING
        // Called from `pause()` and `beginPlayback()`, so it is on the frame that starts the
        // play/pause animation.
        let nowPlayingBegan = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - nowPlayingBegan) * 1000
            if ms > 2 {
                Diagnostics.log(String(format: "now playing info: %.0fms", ms))
            }
        }
#endif
        applySkipIntervals()
        guard let episode = currentEpisode else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyArtist: episode.podcastTitle.isEmpty ? "Podcast" : episode.podcastTitle,
            MPMediaItemPropertyAlbumTitle: episode.podcastAuthor,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: displayTime,
            // The player's answer, not this app's intention. See `isRendering`.
            MPNowPlayingInfoPropertyPlaybackRate: isRendering ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false
        ]

        if let existing = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = existing
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        if let artworkURL = episode.displayArtworkURL {
            Task { await loadNowPlayingArtwork(artworkURL, for: episode.id) }
        }
    }

    private func updateNowPlayingElapsed() {
#if DEBUG || PERF_LOGGING
        let elapsedBegan = CFAbsoluteTimeGetCurrent()
        defer {
            let ms = (CFAbsoluteTimeGetCurrent() - elapsedBegan) * 1000
            if ms > 2 {
                Diagnostics.log(String(format: "now playing elapsed: %.0fms", ms))
            }
        }
#endif
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = displayTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isRendering ? rate : 0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = rate
        info[MPMediaItemPropertyPlaybackDuration] = duration
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadNowPlayingArtwork(_ url: URL, for episodeID: String) async {
        guard var image = await ArtworkCache.shared.image(for: url) else { return }

        // Square, whatever the publisher hung off the episode.
        let cover = currentEpisode?.podcastArtworkURL.flatMap { URL(string: $0)?.secured }
        if let squarer = await SquareArtwork.squarer(
            than: image,
            fallback: cover,
            insteadOf: url,
            maxPixelSize: ArtworkCache.fullPixels
        ) {
            image = squarer
        }

        guard currentEpisode?.id == episodeID else { return }
        let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
