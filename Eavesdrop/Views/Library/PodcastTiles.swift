import SwiftUI

/// Square cover tile used by the grid layout.
struct PodcastGridTile: View {
    var podcast: Podcast
    var showsUnplayedBadge: Bool = true
    /// Titles shrink as the grid gets denser.
    var columnCount: Int = 3
    /// False in artwork-only mode, where the cover carries everything.
    var showsLabels: Bool = true

#if DEBUG || PERF_LOGGING
    /// Body evaluations per tile. A hundred tiles rebuilding on every unrelated
    /// change is the classic reason a SwiftUI grid stutters, and it is invisible
    /// without counting.
    @MainActor
    enum BodyStats {
        static var count = 0
        static func note() {
            count += 1
            if count % 200 == 0 {
                Diagnostics.log("grid tile bodies evaluated=\(count) (metrics generation=\(LibraryMetrics.shared.generation))")
            }
        }
    }
#endif

    var body: some View {
#if DEBUG || PERF_LOGGING
        // `let _ =` rather than a bare call: a ViewBuilder can't hold a Void statement.
        let _ = BodyStats.note()
#endif
        if showsLabels {
            VStack(alignment: .leading, spacing: 7) {
                artwork

                // The show's name and nothing else.
                Text(podcast.title)
                    .font(titleFont)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityDescription)
        } else {
            artwork
                .contentShape(.rect)
                // Artwork-only tiles have no text at all, so the cover has to
                // say what it is here or the button announces nothing.
                .accessibilityElement()
                .accessibilityLabel(accessibilityDescription)
        }
    }

    /// The show, and how much of it is waiting — the two things the tile draws.
    private var accessibilityDescription: String {
        guard showsUnplayedBadge, unplayedCount > 0 else { return podcast.title }
        return "\(podcast.title), \(unplayedCount) unplayed"
    }

    /// Every decoration is an overlay on the artwork itself, so it lands in the
    /// same spot on every tile no matter how tall the title below it is.
    private var artwork: some View {
        ArtworkView(url: podcast.artworkImageURL, cornerRadius: cornerRadius)
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if showsUnplayedBadge, unplayedCount > 0 {
                    Text(unplayedCount, format: .number)
                        .font(.system(size: badgeFontSize, weight: .bold))
                        .monospacedDigit()
                        // The literal, deliberately.
                        .foregroundStyle(Metrics.softTintInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.white, in: .capsule)
                        .padding(5)
                }
            }
    }

    /// Memoised, so scrolling doesn't fault in every episode of every podcast.
    private var unplayedCount: Int {
        LibraryMetrics.shared.unplayedCount(for: podcast)
    }

    private var cornerRadius: CGFloat {
        // Artwork-only tiles sit close together, so a smaller radius keeps the
        // grid reading as a single mosaic rather than scattered pills.
        if !showsLabels { return columnCount >= 4 ? 9 : 11 }
        return columnCount >= 4 ? 13 : Metrics.softTintTileRadius
    }

    private var titleFont: Font {
        .subheadline.weight(.semibold)
    }

    private var badgeFontSize: CGFloat {
        columnCount >= 4 ? 10 : 11
    }
}

/// Row used by the list layout.
struct PodcastListRow: View {
    var podcast: Podcast
    var showsUnplayedBadge: Bool = true

    private var unplayedCount: Int { LibraryMetrics.shared.unplayedCount(for: podcast) }
    private var downloadedCount: Int { LibraryMetrics.shared.downloadedCount(for: podcast) }

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: podcast.artworkImageURL, cornerRadius: 12, maxPixelSize: ArtworkCache.rowPixels)
                .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 3) {
                Text(podcast.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(podcast.displayAuthor)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if showsUnplayedBadge, unplayedCount > 0 {
                        Text("\(unplayedCount) new")
                            .foregroundStyle(Color.appAccent)
                    }
                    if downloadedCount > 0 {
                        Label("\(downloadedCount)", systemImage: "arrow.down.circle.fill")
                    }
                    if podcast.overrideCount > 0 {
                        Label("\(podcast.overrideCount)", systemImage: "slider.horizontal.3")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

/// Folder tile with a stacked 2×2 cover.
struct FolderTile: View {
    var folder: Folder
    var showsUnplayedBadge: Bool = true
    var columnCount: Int = 3
    var showsLabels: Bool = true
    /// Artwork-only layout: the name alone, no count beneath it.
    var showsName: Bool = false

    private var folderUnplayed: Int { LibraryMetrics.shared.unplayedCount(for: folder) }

    var body: some View {
        if showsLabels {
            VStack(alignment: .leading, spacing: 7) {
                cover

                VStack(alignment: .leading, spacing: 1) {
                    Text(folder.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)

                    Text(showsUnplayedBadge && folderUnplayed > 0
                         ? "\(folderUnplayed) new"
                         : "\(folder.podcastCount) podcasts")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        } else if showsName {
            VStack(alignment: .leading, spacing: 4) {
                cover

                Text(folder.name)
                    // The same size it is in Grid. Smaller read as a caption on
                    // the artwork rather than as the folder's name.
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        } else {
            cover.contentShape(.rect)
        }
    }

    private var cover: some View {
        StackedArtworkView(
            urls: folder.coverArtworkURLs,
            cornerRadius: cornerRadius,
            placeholderSymbol: "folder.fill",
            tint: .appAccent
        )
        .overlay(alignment: .bottomLeading) {
            // No glyph. Every folder wore the same one unless somebody had gone
            // looking for the picker, and the covers underneath already say what
            // this folder is far better than a symbol could.
            HStack(spacing: 3) {
                Text("\(folder.podcastCount)")
            }
            .font(.system(size: columnCount >= 4 ? 10 : 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(.black.opacity(0.5), in: .capsule)
            .padding(5)
        }
    }

    private var cornerRadius: CGFloat {
        if !showsLabels { return columnCount >= 4 ? 9 : 11 }
        return columnCount >= 4 ? 13 : Metrics.softTintTileRadius
    }
}
