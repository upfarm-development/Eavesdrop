import Foundation
import Testing

@testable import Eavesdrop

/// Reading the three shapes publishers actually ship.
struct TranscriptServiceTests {

    // MARK: - Choosing between them

    /// A feed may offer the same words four ways. Order in the feed means
    /// nothing, so the one that can follow the audio has to win.
    @Test("a timed format beats an untimed one, whatever order they appear in")
    func rankingPrefersTimedFormats() {
        let json = TranscriptFormat.rank(forType: "application/json", isCaptions: false)
        let vtt = TranscriptFormat.rank(forType: "text/vtt", isCaptions: false)
        let srt = TranscriptFormat.rank(forType: "application/srt", isCaptions: false)
        let html = TranscriptFormat.rank(forType: "text/html", isCaptions: false)

        #expect(json > vtt)
        #expect(vtt > srt)
        #expect(srt > html)
    }

    @Test("a captions track loses to the same format written out")
    func captionsRankLower() {
        #expect(
            TranscriptFormat.rank(forType: "text/vtt", isCaptions: true)
            < TranscriptFormat.rank(forType: "text/vtt", isCaptions: false)
        )
    }

    @Test("an unknown type is never chosen")
    func unknownTypeScoresZero() {
        #expect(TranscriptFormat.rank(forType: "application/pdf", isCaptions: false) == 0)
        #expect(TranscriptFormat.format(forType: "application/pdf") == nil)
    }

    // MARK: - Timestamps

    @Test("timestamps parse in both formats' spellings")
    func timestamps() {
        #expect(TranscriptService.seconds("00:00:05.000") == 5)
        #expect(TranscriptService.seconds("00:01:30.500") == 90.5)
        // SubRip writes the fraction with a comma.
        #expect(TranscriptService.seconds("00:01:30,500") == 90.5)
        // VTT allows the hour to be dropped.
        #expect(TranscriptService.seconds("02:30.000") == 150)
        // And positioning after the timestamp, which is not part of the time.
        #expect(TranscriptService.seconds("00:00:05.000 line:0%") == 5)
    }

    // MARK: - WebVTT

    @Test("reads cues, and strips the markup VTT allows inside them")
    func vtt() {
        let document = """
        WEBVTT

        1
        00:00:00.000 --> 00:00:04.000
        <v Alice>Welcome to the show.

        2
        00:00:04.000 --> 00:00:09.000
        Today we are talking about <b>bamboo</b>.
        """

        let cues = TranscriptService.parseCueList(document, fallbackEnd: 600)

        #expect(cues.count == 2)
        #expect(cues[0].text == "Welcome to the show.")
        #expect(cues[1].text == "Today we are talking about bamboo.")
        #expect(cues[1].start == 4)
    }

    @Test("a speaker prefix is lifted out of the line")
    func vttSpeakerPrefix() {
        let document = """
        WEBVTT

        00:00:00.000 --> 00:00:04.000
        Alice Kim: Welcome to the show.
        """

        let cues = TranscriptService.parseCueList(document, fallbackEnd: 600)

        #expect(cues.first?.speaker == "Alice Kim")
        #expect(cues.first?.text == "Welcome to the show.")
    }

    /// A colon is ordinary punctuation. Taking everything before one as a name
    /// turns a sentence into a speaker nobody is.
    @Test("a colon mid-sentence is not read as a speaker")
    func vttColonIsNotASpeaker() {
        let document = """
        WEBVTT

        00:00:00.000 --> 00:00:04.000
        The thing about all of this is: nobody actually knew.
        """

        let cues = TranscriptService.parseCueList(document, fallbackEnd: 600)

        #expect(cues.first?.speaker == nil)
        #expect(cues.first?.text.hasPrefix("The thing about") == true)
    }

    // MARK: - SubRip

    @Test("SubRip parses, carriage returns and all")
    func srt() {
        let document = "1\r\n00:00:01,000 --> 00:00:03,000\r\nFirst line.\r\n\r\n2\r\n00:00:03,000 --> 00:00:06,000\r\nSecond line.\r\n"

        let cues = TranscriptService.parseCueList(document, fallbackEnd: 600)

        #expect(cues.count == 2)
        #expect(cues[0].text == "First line.")
        #expect(cues[1].start == 3)
    }

    // MARK: - Podcasting 2.0 JSON

    /// Segments are words, not lines. One row each is a column of single words.
    @Test("word segments are gathered into readable lines")
    func jsonSegmentsBecomeLines() throws {
        let document = """
        {"segments": [
          {"speaker": "Alice", "startTime": 0.0, "endTime": 0.5, "body": "Welcome"},
          {"speaker": "Alice", "startTime": 0.5, "endTime": 1.0, "body": "to"},
          {"speaker": "Alice", "startTime": 1.0, "endTime": 1.5, "body": "the"},
          {"speaker": "Alice", "startTime": 1.5, "endTime": 2.0, "body": "show."},
          {"speaker": "Bob", "startTime": 2.0, "endTime": 2.5, "body": "Glad"},
          {"speaker": "Bob", "startTime": 2.5, "endTime": 3.0, "body": "to be here."}
        ]}
        """

        let cues = TranscriptService.parseJSON(Data(document.utf8), fallbackEnd: 600)

        #expect(cues.count == 2, "one line a speaker, not one a word")
        #expect(cues[0].speaker == "Alice")
        #expect(cues[0].text == "Welcome to the show.")
        #expect(cues[1].speaker == "Bob")
        #expect(cues[1].start == 2.0)
    }

    // MARK: - Untimed

    /// No timings, so it cannot follow the audio — but it is still the episode's
    /// words, and reading them is most of why anybody opens this.
    @Test("html is kept as one untimed cue with its tags removed")
    func plainHTML() {
        let cues = TranscriptService.parsePlain("<p>Hello <b>there</b>.</p>")

        #expect(cues.count == 1)
        #expect(cues.first?.text.contains("Hello there.") == true)
        #expect(cues.first?.start == 0)
    }

    // MARK: - Shared

    @Test("a cue with no end of its own borrows the next one's start")
    func endsAreFilledIn() {
        let document = """
        WEBVTT

        00:00:10.000 --> 00:00:10.000
        First.

        00:00:20.000 --> 00:00:25.000
        Second.
        """

        let cues = TranscriptService.parseCueList(document, fallbackEnd: 600)

        #expect(cues[0].end == 20, "closed by what follows it")
        #expect(cues[1].end == 25)
    }

    @Test("cues are renumbered in reading order however the document was ordered")
    func renumbered() {
        let document = """
        WEBVTT

        00:00:20.000 --> 00:00:25.000
        Second.

        00:00:10.000 --> 00:00:15.000
        First.
        """

        let cues = TranscriptService.parseCueList(document, fallbackEnd: 600)

        #expect(cues.map(\.text) == ["First.", "Second."])
        #expect(cues.map(\.id) == [0, 1])
    }
}
