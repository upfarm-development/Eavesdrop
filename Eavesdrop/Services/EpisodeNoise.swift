import Foundation

/// Episodes that are about a podcast rather than an episode of it.
enum EpisodeNoise {
    /// Matched against the title, lowercased and folded.
    static let phrases = [
        "trailer",
        "teaser",
        "promo",
        "introducing",
        "sneak peek",
        "coming soon",
        "out now",
        "subscribe now"
    ]

    /// Whether a title reads as an announcement rather than an episode.
    static func isNoise(title: String) -> Bool {
        let folded = title
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)

        return phrases.contains { phrase in
            contains(folded, word: phrase)
        }
    }

    /// A phrase that stands on its own, rather than one buried inside a longer
    /// word. Punctuation and whitespace both count as boundaries, so "Trailer:"
    /// and "(trailer)" match while "trailers-park" does not.
    private static func contains(_ text: String, word phrase: String) -> Bool {
        var searchRange = text.startIndex..<text.endIndex

        while let found = text.range(of: phrase, options: [], range: searchRange) {
            let beforeOK = found.lowerBound == text.startIndex
                || !text[text.index(before: found.lowerBound)].isLetter
            let afterOK = found.upperBound == text.endIndex
                || !text[found.upperBound].isLetter

            if beforeOK && afterOK { return true }

            guard found.upperBound < text.endIndex else { return false }
            searchRange = found.upperBound..<text.endIndex
        }
        return false
    }
}
