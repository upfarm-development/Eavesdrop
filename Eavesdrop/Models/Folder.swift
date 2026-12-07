import Foundation
import SwiftData

@Model
final class Folder {
    var name: String = ""
    var symbol: String = "folder.fill"
    var tintName: String = TintName.indigo.rawValue
    var sortIndex: Int = 0
    var dateCreated: Date = Date()

    /// The inverse lives on `Podcast.folder`.
    // CloudKit refuses to mirror a store where any relationship is non-optional —
    // to-many included, which is easy to miss. The stored side is therefore
    // optional; callers keep using a plain array through the accessor below.
    var storedPodcasts: [Podcast]?

    var podcasts: [Podcast] {
        get { storedPodcasts ?? [] }
        set { storedPodcasts = newValue }
    }

    init(name: String, symbol: String = "folder.fill", tintName: String = TintName.indigo.rawValue, sortIndex: Int = 0) {
        self.name = name
        self.symbol = symbol
        self.tintName = tintName
        self.sortIndex = sortIndex
        self.dateCreated = .now
    }

    var tint: TintName { TintName(rawValue: tintName) ?? .indigo }

    var podcastCount: Int { podcasts.count }

    /// Up to four artworks, newest additions first, for the folder's stacked cover.
    var coverArtworkURLs: [URL] {
        podcasts
            .sorted { $0.sortIndex < $1.sortIndex }
            .compactMap(\.artworkImageURL)
            .prefix(4)
            .map { $0 }
    }
}
