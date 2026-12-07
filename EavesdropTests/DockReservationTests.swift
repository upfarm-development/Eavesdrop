import CoreGraphics
import Testing

@testable import Eavesdrop

/// What a pushed screen reserves for the dock, which must not follow it up and
/// down as it folds.
struct DockReservationTests {
    @Test("nothing is reserved before the dock has been measured")
    func startsAtZero() {
        let reservation = DockReservation()
        #expect(reservation.height(hasEpisode: false) == 0)
        #expect(reservation.height(hasEpisode: true) == 0)
    }

    @Test("the unfolded height is what is kept")
    func keepsTheUnfoldedHeight() {
        var reservation = DockReservation()
        reservation.note(132, hasEpisode: true)
        #expect(reservation.height(hasEpisode: true) == 132)
    }

    /// Folding shortens the dock. A reservation that followed it was what made a
    /// short list shake at the bottom.
    @Test("a folded, shorter measurement does not shrink it")
    func foldingDoesNotShrinkIt() {
        var reservation = DockReservation()
        reservation.note(132, hasEpisode: true)
        reservation.note(74, hasEpisode: true)
        #expect(reservation.height(hasEpisode: true) == 132)
    }

    @Test("the frames of an unfold animation settle on the full height")
    func unfoldAnimationEndsAtFullHeight() {
        var reservation = DockReservation()
        reservation.note(132, hasEpisode: true)
        for frame in [74, 90, 108, 124, 132] as [CGFloat] {
            reservation.note(frame, hasEpisode: true)
            #expect(reservation.height(hasEpisode: true) == 132)
        }
    }

    @Test("a taller dock replaces a shorter one")
    func growsWhenTheDockDoes() {
        var reservation = DockReservation()
        reservation.note(83, hasEpisode: true)
        reservation.note(132, hasEpisode: true)
        #expect(reservation.height(hasEpisode: true) == 132)
    }

    @Test("with and without something playing are kept apart")
    func arrangementsAreSeparate() {
        var reservation = DockReservation()
        reservation.note(132, hasEpisode: true)
        reservation.note(83, hasEpisode: false)
        #expect(reservation.height(hasEpisode: true) == 132)
        #expect(reservation.height(hasEpisode: false) == 83)
    }
}
