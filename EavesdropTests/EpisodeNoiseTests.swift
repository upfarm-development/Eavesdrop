import Foundation
import Testing

@testable import Eavesdrop

/// What counts as an announcement rather than an episode.
struct EpisodeNoiseTests {

    @Test("the vocabulary of advertising is caught", arguments: [
        "Trailer",
        "Season 4 Trailer",
        "TRAILER: what's coming",
        "Introducing: The Rest Is History",
        "Promo — our new show",
        "A teaser for next week",
        "Sneak peek at Tuesday",
        "Coming soon to this feed",
        "Out now: the new series"
    ])
    func announcements(_ title: String) {
        #expect(EpisodeNoise.isNoise(title: title))
    }

    /// The half that matters. A filter that eats a real episode is worse than one
    /// that lets a trailer through: the trailer is two minutes and visible, the
    /// missing episode is neither.
    @Test("real episodes are left alone", arguments: [
        "The Premier League Season Preview",
        "Bonus: extra time with the panel",
        "A special episode on the election",
        "Promotion and relegation explained",
        "Trailers, and other things we hate about cinema",
        "Introduction to quantum computing",
        "What comes next"
    ])
    func realEpisodes(_ title: String) {
        #expect(EpisodeNoise.isNoise(title: title) == false)
    }

    /// Matching is word-aware, so a phrase buried inside a longer word is not a
    /// match — "promo" inside "promotion" being the case that would bite.
    @Test("a phrase inside a longer word is not a match")
    func wordBoundaries() {
        #expect(EpisodeNoise.isNoise(title: "Promotion") == false)
        #expect(EpisodeNoise.isNoise(title: "Trailerpark diaries") == false)
        #expect(EpisodeNoise.isNoise(title: "(Trailer)"))
        #expect(EpisodeNoise.isNoise(title: "Ep 4 — trailer!"))
    }

    @Test("case and accents do not matter")
    func folding() {
        #expect(EpisodeNoise.isNoise(title: "TRAILER"))
        #expect(EpisodeNoise.isNoise(title: "tRaIlEr"))
    }
}
