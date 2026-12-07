import SwiftUI

/// Cached podcast artwork with a graceful placeholder while it loads.
struct ArtworkView: View {
    var url: URL?
    var cornerRadius: CGFloat = Metrics.artworkRadius
    var fallbackSymbol: String = "waveform"
    /// Decode size. Thumbnails are the default; the full player opts into more.
    var maxPixelSize: CGFloat = ArtworkCache.thumbnailPixels
    /// Thumbnails crop to fill their square. Somewhere the artwork is the subject
    /// — the full player — it should be shown whole instead: episode art is often
    /// a wide banner, and filling a square lops the ends off it.
    var fitsWhole: Bool = false
    /// Used when `url` turns out to be a banner rather than a cover. Plenty of
    /// feeds hang the same wide promo image off every episode (9to5Mac's is
    /// 1000×500), and the show's own square art is the better subject.
    var squareFallback: URL?

    @State private var image: UIImage?
    @State private var didFail = false

    var body: some View {
        Group {
            if fitsWhole, let image {
                // Sized by the image's own ratio, so the rounded corners and border
                // hug the artwork rather than an empty square around it.
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit)
                    .clipShape(.rect(cornerRadius: cornerRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                    }
            } else {
                filled
            }
        }
        .task(id: url) { await load() }
        // Decorative.
        .accessibilityHidden(true)
    }

    private var filled: some View {
        // Color.clear adopts whatever size is proposed, so the `.fill` image can
        // never push the layout wider than its container.
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .transition(.opacity)
                } else {
                    placeholder
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
            }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.secondary.opacity(0.28), Color.secondary.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: didFail || url == nil ? fallbackSymbol : "waveform")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.secondary)
                .opacity(url == nil || didFail ? 1 : 0.4)
        }
    }


#if DEBUG || PERF_LOGGING
    /// Counted rather than timed individually: a scroll produces hundreds of these
    /// and one line per load would drown the log.
    @MainActor
    enum LoadStats {
        static var count = 0
        static var cacheHits = 0
        static var totalMS: Double = 0
        static var worstMS: Double = 0

        static func note(hit: Bool, ms: Double) {
            count += 1
            if hit { cacheHits += 1 }
            totalMS += ms
            worstMS = max(worstMS, ms)
            if count % 50 == 0 {
                Diagnostics.log(String(
                    format: "artwork loads=%d hits=%d total=%.0fms worst=%.0fms",
                    count, cacheHits, totalMS, worstMS
                ))
            }
        }
    }
#endif

    private func load() async {
#if DEBUG || PERF_LOGGING
        let diagStart = CFAbsoluteTimeGetCurrent()
        var wasHit = false
        defer {
            LoadStats.note(hit: wasHit, ms: (CFAbsoluteTimeGetCurrent() - diagStart) * 1000)
        }
#endif
        guard let url else {
            image = nil
            return
        }

        // Cells are recycled constantly while scrolling. If the image is already in
        // memory, show it in this same frame — no await, no fade-in per cell.
        if let cached = ArtworkCache.shared.cachedImage(for: url, maxPixelSize: maxPixelSize) {
#if DEBUG || PERF_LOGGING
            wasHit = true
#endif
            if let better = await squarer(than: cached) {
                image = better
            } else {
                image = cached
            }
            return
        }

        guard let loaded = await ArtworkCache.shared.image(for: url, maxPixelSize: maxPixelSize) else {
            didFail = true
            return
        }

        let chosen = await squarer(than: loaded) ?? loaded
        withAnimation(.easeOut(duration: 0.22)) { image = chosen }
    }

    /// The fallback cover, but only when the image we were given is a banner and
    /// the fallback is actually squarer. Nil means keep what we have.
    private func squarer(than candidate: UIImage) async -> UIImage? {
        await SquareArtwork.squarer(
            than: candidate,
            fallback: squareFallback,
            insteadOf: url,
            maxPixelSize: maxPixelSize
        )
    }
}

extension ArtworkView {
    /// Artwork for an episode, with the show's cover standing by.
    init(
        episode: Episode,
        cornerRadius: CGFloat = Metrics.artworkRadius,
        maxPixelSize: CGFloat = ArtworkCache.thumbnailPixels,
        fitsWhole: Bool = false
    ) {
        self.init(
            url: episode.displayArtworkURL,
            cornerRadius: cornerRadius,
            maxPixelSize: maxPixelSize,
            fitsWhole: fitsWhole,
            squareFallback: episode.podcastArtworkURL.flatMap { URL(string: $0)?.secured }
        )
    }
}

extension ArtworkView {
    /// The show's cover, for an episode, ignoring whatever art the episode carries.
    init(
        podcastFor episode: Episode,
        cornerRadius: CGFloat = Metrics.artworkRadius,
        maxPixelSize: CGFloat = ArtworkCache.thumbnailPixels,
        fitsWhole: Bool = false
    ) {
        let cover = episode.podcastArtworkURL.flatMap { URL(string: $0)?.secured }
        self.init(
            url: cover ?? episode.displayArtworkURL,
            cornerRadius: cornerRadius,
            maxPixelSize: maxPixelSize,
            fitsWhole: fitsWhole,
            squareFallback: nil
        )
    }
}

/// When episode art is a banner and the show's cover should stand in for it.
enum SquareArtwork {
    /// How far from square an image can be before it reads as a banner.
    static let tolerance: ClosedRange<CGFloat> = 0.85...1.18

    static func isSquare(_ image: UIImage) -> Bool {
        tolerance.contains(image.size.width / max(image.size.height, 1))
    }

    /// Nil means keep what you have: either the candidate is square enough, or
    /// the fallback is no better.
    static func squarer(
        than candidate: UIImage,
        fallback: URL?,
        insteadOf url: URL?,
        maxPixelSize: CGFloat
    ) async -> UIImage? {
        guard let fallback, fallback != url else { return nil }
        let ratio = candidate.size.width / max(candidate.size.height, 1)
        guard !tolerance.contains(ratio) else { return nil }

        guard let image = await ArtworkCache.shared.image(for: fallback, maxPixelSize: maxPixelSize) else {
            return nil
        }
        let fallbackRatio = image.size.width / max(image.size.height, 1)
        return abs(fallbackRatio - 1) < abs(ratio - 1) ? image : nil
    }
}

/// The 2×2 stack used for folder and playlist covers.
struct StackedArtworkView: View {
    var urls: [URL]
    var cornerRadius: CGFloat = Metrics.artworkRadius
    var placeholderSymbol: String = "folder.fill"
    var tint: Color = .indigo

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 2
            let cell = (geo.size.width - gap) / 2

            if urls.isEmpty {
                ZStack {
                    LinearGradient(
                        colors: [tint.opacity(0.55), tint.opacity(0.2)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: placeholderSymbol)
                        .font(.system(size: geo.size.width * 0.3, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
            } else if urls.count == 1 {
                ArtworkView(url: urls[0], cornerRadius: 0)
            } else if urls.count == 2 {
                // Two full-height halves, not a 2×2 with two cells left empty:
                // blank tinted squares read as artwork that failed to load rather
                // than as a folder that holds two shows.
                HStack(spacing: gap) {
                    ArtworkView(url: urls[0], cornerRadius: 0)
                        .frame(width: cell, height: geo.size.height)
                    ArtworkView(url: urls[1], cornerRadius: 0)
                        .frame(width: cell, height: geo.size.height)
                }
            } else if urls.count == 3 {
                // One tall, two stacked beside it — the arrangement fills the
                // square exactly, so three shows look as deliberate as four.
                HStack(spacing: gap) {
                    ArtworkView(url: urls[0], cornerRadius: 0)
                        .frame(width: cell, height: geo.size.height)
                    VStack(spacing: gap) {
                        ArtworkView(url: urls[1], cornerRadius: 0)
                            .frame(width: cell, height: cell)
                        ArtworkView(url: urls[2], cornerRadius: 0)
                            .frame(width: cell, height: cell)
                    }
                }
            } else {
                let slots = Array(urls.prefix(4))
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        cellView(slots, 0, size: cell)
                        cellView(slots, 1, size: cell)
                    }
                    HStack(spacing: gap) {
                        cellView(slots, 2, size: cell)
                        cellView(slots, 3, size: cell)
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private func cellView(_ slots: [URL], _ index: Int, size: CGFloat) -> some View {
        if index < slots.count {
            ArtworkView(url: slots[index], cornerRadius: 0)
                .frame(width: size, height: size)
        } else {
            tint.opacity(0.22)
                .frame(width: size, height: size)
        }
    }
}
