import Foundation
import SwiftData

/// A saved timestamp inside an episode.
@Model
final class Bookmark {
    #Index<Bookmark>([\.episodeID])

    var createdAt: Date = Date()
    /// Seconds from the start of the episode.
    var position: Double = 0
    var note: String = ""

    /// `Episode.identity(feedURL:guid:)`, not a relationship: bookmarks sync and
    /// episodes no longer do, and SwiftData relationships cannot cross between the
    /// two stores.
    var episodeID: String = ""

    init(position: Double, note: String = "", episodeID: String) {
        self.createdAt = .now
        self.position = position
        self.note = note
        self.episodeID = episodeID
    }

    var positionText: String { Episode.clockFormatter(position) }
}
