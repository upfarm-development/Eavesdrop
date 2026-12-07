import Foundation
import SwiftData

/// What a listener has done to an episode, kept apart from the episode itself.
@Model
final class EpisodeState {
    /// `Episode.identity(feedURL:guid:)`. Not a unique constraint — CloudKit
    /// permits none, same as everywhere else in this schema.
    var id: String = ""

    /// The feed this belongs to, so a show's state can be found without reading
    /// every record.
    var feedURL: String = ""

    var playbackPosition: Double = 0
    var isPlayed: Bool = false
    var playedAt: Date?
    var addedAt: Date?
    var isInQueue: Bool = false
    /// Where in Up Next it sits.
    var queueOrder: Int = 0
    /// When it was last played, which ranks Continue Listening and has to survive
    /// a restore or the section comes back empty on a new device.
    var lastPlayedAt: Date?
    /// Added because it was downloaded rather than chosen, so removing the
    /// download can take it off the shelf again.
    var addedByDownload: Bool = false
    /// Waved away on the Latest screen. Not the same as played and not the same
    /// as queued: it is "I have seen this and I don't want it", which nothing
    /// else here records.
    var dismissedAt: Date?

    /// Last written locally. Two devices editing the same episode is a plain
    /// conflict that CloudKit resolves last-writer-wins; this at least makes the
    /// outcome inspectable.
    var updatedAt: Date = Date()

    init(id: String, feedURL: String) {
        self.id = id
        self.feedURL = feedURL
    }

    /// Copies the listening state off an episode. Returns whether anything
    /// actually differed, so an unchanged record is never written — every write
    /// here is a CloudKit export.
    @discardableResult
    func absorb(_ episode: Episode) -> Bool {
        var changed = false

        func set<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<EpisodeState, Value>, _ value: Value) {
            guard self[keyPath: keyPath] != value else { return }
            self[keyPath: keyPath] = value
            changed = true
        }

        set(\.playbackPosition, episode.playbackPosition)
        set(\.isPlayed, episode.isPlayed)
        set(\.playedAt, episode.playedAt)
        set(\.addedAt, episode.addedAt)
        set(\.isInQueue, episode.isInQueue)
        set(\.queueOrder, episode.queueOrder)
        set(\.lastPlayedAt, episode.lastPlayedAt)
        set(\.addedByDownload, episode.addedByDownload)
        set(\.dismissedAt, episode.dismissedAt)

        if changed { updatedAt = .now }
        return changed
    }

    /// Writes the state back onto an episode, which is what a restore does once
    /// the feeds have been fetched again.
    func apply(to episode: Episode) {
        episode.playbackPosition = playbackPosition
        episode.isPlayed = isPlayed
        episode.playedAt = playedAt
        episode.addedAt = addedAt
        episode.isInQueue = isInQueue
        episode.queueOrder = queueOrder
        episode.lastPlayedAt = lastPlayedAt
        episode.addedByDownload = addedByDownload
        episode.dismissedAt = dismissedAt
    }
}
