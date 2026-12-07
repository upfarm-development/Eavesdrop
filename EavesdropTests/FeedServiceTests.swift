import Foundation
import Testing
@testable import Eavesdrop

/// `FeedService.parse(data:)` — the pure half, with no network in it.
struct FeedServiceTests {
    /// Shaped after the feeds that caused trouble: entities in the channel
    /// description, a CDATA block, an iTunes duration as clock time, and a season
    /// number.
    static let rss = """
    <?xml version="1.0" encoding="utf-8"?>
    <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
      <channel>
        <title>Henrettelsespodden</title>
        <itunes:author>Untold</itunes:author>
        <description><![CDATA[<p>Der f&aring;r du alle episodene, reklamefritt.</p>]]></description>
        <itunes:image href="https://example.com/art.jpg"/>
        <link>https://example.com</link>
        <itunes:category text="True Crime"/>
        <item>
          <!-- Inside CDATA deliberately. XML predefines only &amp; &lt; &gt;
               &quot; and &apos;, so a bare &aring; is a fatal parse error and no
               real feed writes one — they wrap the HTML in CDATA, which is how
               these entities reach us in the first place. -->
          <title><![CDATA[Bl&aring;b&aelig;r &amp; bl&oslash;tkake]]></title>
          <guid>episode-1</guid>
          <description><![CDATA[<p>Om de henrettede. Hvem var de?</p>]]></description>
          <pubDate>Tue, 05 Aug 2026 06:00:00 +0000</pubDate>
          <itunes:duration>01:02:03</itunes:duration>
          <itunes:season>2</itunes:season>
          <enclosure url="https://example.com/1.mp3" length="12345" type="audio/mpeg"/>
        </item>
        <item>
          <title>Second</title>
          <guid>episode-2</guid>
          <pubDate>Wed, 06 Aug 2026 06:00:00 +0000</pubDate>
          <enclosure url="https://example.com/2.mp3" length="222" type="audio/mpeg"/>
        </item>
      </channel>
    </rss>
    """

    private func parsed() throws -> ParsedFeed {
        try FeedService.parse(data: Data(Self.rss.utf8))
    }

    @Test("reads the channel")
    func channel() throws {
        let feed = try parsed()
        #expect(feed.title == "Henrettelsespodden")
        #expect(feed.author == "Untold")
        #expect(feed.artworkURL == "https://example.com/art.jpg")
        #expect(feed.categories.contains("True Crime"))
    }

    /// The bug this whole area exists for: entities inside CDATA, which the XML
    /// parser hands over as raw bytes and does not decode itself.
    @Test("decodes entities in a CDATA description")
    func decodesCDATA() throws {
        let feed = try parsed()
        #expect(feed.summary == "Der får du alle episodene, reklamefritt.")
        #expect(!feed.summary.contains("&aring;"))
    }

    @Test("decodes entities in an episode title")
    func decodesTitle() throws {
        let feed = try parsed()
        #expect(feed.episodes.first?.title == "Blåbær & bløtkake")
    }

    @Test("reads episodes, newest last as written")
    func episodes() throws {
        let feed = try parsed()
        #expect(feed.episodes.count == 2)

        let first = try #require(feed.episodes.first)
        #expect(first.guid == "episode-1")
        #expect(first.audioURL == "https://example.com/1.mp3")
        #expect(first.byteLength == 12345)
        #expect(first.seasonNumber == 2)
        #expect(first.duration == 3723)  // 01:02:03
        #expect(first.summary == "Om de henrettede. Hvem var de?")
    }

    @Test("an episode without optional fields still parses")
    func sparseEpisode() throws {
        let feed = try parsed()
        let second = try #require(feed.episodes.last)
        #expect(second.title == "Second")
        #expect(second.seasonNumber == nil)
        #expect(second.duration == 0)
    }

    @Test("rejects something that isn't a feed")
    func rejectsNonFeed() {
        #expect(throws: (any Error).self) {
            try FeedService.parse(data: Data("<html><body>nope</body></html>".utf8))
        }
    }

    /// A feed that isn't UTF-8 should keep its text rather than lose it, which is why CDATA falls
    /// back to Latin-1 instead of dropping the block.
    @Test("a Latin-1 feed keeps its description")
    func latin1() throws {
        let feed = """
        <?xml version="1.0" encoding="iso-8859-1"?>
        <rss version="2.0"><channel>
          <title>Blåbær</title>
          <description><![CDATA[Der får du alle episodene.]]></description>
        </channel></rss>
        """
        let data = try #require(feed.data(using: .isoLatin1))

        let parsed = try FeedService.parse(data: data)
        #expect(parsed.title == "Blåbær")
        #expect(parsed.summary == "Der får du alle episodene.")
    }
}

/// The backoff for feeds that ignore conditional requests.
@Suite("Feeds that ignore validators")
struct FeedBackoffTests {
    @Test("a feed that answers properly keeps the ordinary window")
    func honouringFeedIsAskedAtFullRate() {
        let base: TimeInterval = 15 * 60
        #expect(FeedCache.refreshWindow(base: base, ignoringValidators: false) == base)
    }

    @Test("a feed that ignores them is asked on the hour")
    func ignoringFeedIsAskedLessOften() {
        let window = FeedCache.refreshWindow(base: 15 * 60, ignoringValidators: true)
        #expect(window == 60 * 60)
    }

    /// The window only ever grows. A base longer than the backoff — someone
    /// raising the sweep's interval — must not quietly shorten it.
    @Test("backoff never asks more often than the base window")
    func backoffOnlyLengthens() {
        let long: TimeInterval = 4 * 60 * 60
        #expect(FeedCache.refreshWindow(base: long, ignoringValidators: true) == long)
    }

    /// Validators stored before the streak existed have no such key.
    @Test("validators saved before the streak existed still decode")
    func olderValidatorsStillDecode() throws {
        let legacy = #"{"etag":"abc","lastModified":"Mon, 01 Jan 2026 00:00:00 GMT","bodyHash":"deadbeef"}"#
        let decoded = try JSONDecoder().decode(
            FeedCache.Validators.self,
            from: Data(legacy.utf8)
        )
        #expect(decoded.etag == "abc")
        #expect(decoded.bodyHash == "deadbeef")
        #expect((decoded.unchangedStreak ?? 0) == 0, "no streak recorded yet is not a streak")
    }
}
