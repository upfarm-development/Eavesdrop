import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// OPML import and export — the format a library moves in and out on.
@MainActor
struct OPMLServiceTests {
    static let opml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <opml version="1.0">
      <head><title>Subscriptions</title></head>
      <body>
        <outline text="Loose Show" type="rss" xmlUrl="https://example.com/loose.xml"/>
        <outline text="Nordisk">
          <outline text="Blåbær" type="rss" xmlUrl="https://example.com/one.xml"/>
          <outline text="Sm&#248;r &amp; brød" type="rss" xmlUrl="https://example.com/two.xml"/>
        </outline>
        <outline text="No feed here"/>
      </body>
    </opml>
    """

    @Test("reads feeds, including the ones inside a folder")
    func parsesEntries() throws {
        let entries = try OPMLService.parse(data: Data(Self.opml.utf8))
        #expect(entries.count == 3)
        #expect(entries.map(\.feedURL).contains("https://example.com/loose.xml"))
    }

    @Test("an outline with no feed URL is not a subscription")
    func skipsFolderOutlines() throws {
        let entries = try OPMLService.parse(data: Data(Self.opml.utf8))
        #expect(!entries.contains { $0.title == "No feed here" })
        #expect(!entries.contains { $0.feedURL.isEmpty })
    }

    @Test("nesting becomes a folder name")
    func readsFolders() throws {
        let entries = try OPMLService.parse(data: Data(Self.opml.utf8))
        let inFolder = entries.filter { $0.folderName == "Nordisk" }
        #expect(inFolder.count == 2)

        let loose = try #require(entries.first { $0.feedURL.hasSuffix("loose.xml") })
        #expect(loose.folderName == nil)
    }

    /// Attribute values are XML, so entities here are decoded by the parser, and
    /// a title carrying an ampersand has to survive both directions.
    @Test("decodes entities in titles")
    func decodesTitles() throws {
        let entries = try OPMLService.parse(data: Data(Self.opml.utf8))
        #expect(entries.contains { $0.title == "Smør & brød" })
    }

    @Test("rejects a file that isn't OPML")
    func rejectsNonOPML() {
        #expect(throws: (any Error).self) {
            try OPMLService.parse(data: Data("just some text".utf8))
        }
    }

    /// Exported markup has to survive its own parser, ampersands and all — the
    /// escaping is hand-rolled, so this is the check that it agrees with itself.
    @Test("exporting and re-importing keeps every feed")
    func roundTrips() throws {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)

        let folder = Folder(name: "Nordisk & Co")
        context.insert(folder)

        let plain = Podcast(feedURL: "https://example.com/a.xml", title: "Plain Show")
        let awkward = Podcast(feedURL: "https://example.com/b.xml?x=1&y=2", title: "Smør & brød <live>")
        awkward.folder = folder
        context.insert(plain)
        context.insert(awkward)
        try context.save()

        let exported = OPMLService.export(podcasts: [plain, awkward], folders: [folder])
        let reimported = try OPMLService.parse(data: Data(exported.utf8))

        #expect(Set(reimported.map(\.feedURL)) == [
            "https://example.com/a.xml",
            "https://example.com/b.xml?x=1&y=2"
        ])
        #expect(reimported.contains { $0.title == "Smør & brød <live>" })
        #expect(reimported.first { $0.feedURL.contains("b.xml") }?.folderName == "Nordisk & Co")
    }
}
