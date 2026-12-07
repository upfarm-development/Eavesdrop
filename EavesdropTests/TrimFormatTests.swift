import Foundation
import Testing

@testable import Eavesdrop

/// How a trim length reads once it is past a minute.
struct TrimFormatTests {
    @Test("nothing trimmed says so in words")
    func zeroReadsAsOff() {
        #expect(Tuning.formatSkip(0) == "Off")
    }

    @Test("under a minute stays in seconds")
    func secondsBelowAMinute() {
        #expect(Tuning.formatSkip(5) == "5s")
        #expect(Tuning.formatSkip(45) == "45s")
        #expect(Tuning.formatSkip(55) == "55s")
    }

    @Test("a minute and over reads as minutes and seconds")
    func minutesAndSeconds() {
        #expect(Tuning.formatSkip(60) == "1m")
        #expect(Tuning.formatSkip(70) == "1m 10s")
        #expect(Tuning.formatSkip(115) == "1m 55s")
        #expect(Tuning.formatSkip(125) == "2m 5s")
    }

    @Test("a whole number of minutes drops the seconds")
    func wholeMinutes() {
        #expect(Tuning.formatSkip(120) == "2m")
        #expect(Tuning.formatSkip(300) == "5m")
        #expect(Tuning.formatSkip(Tuning.skipRange.upperBound) == "10m")
    }

    /// Two of these share a row, beside a stepper that cannot shrink, so the
    /// widest reading is what decides whether the pair fits side by side.
    @Test("no reading in range is wider than six characters")
    func staysNarrow() {
        let widest = stride(from: Tuning.skipRange.lowerBound, through: Tuning.skipRange.upperBound, by: Tuning.skipStep)
            .map { Tuning.formatSkip($0).count }
            .max()
        #expect(widest == 6)
    }
}
