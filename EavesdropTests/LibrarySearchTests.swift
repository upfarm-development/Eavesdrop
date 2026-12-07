import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// Searching the library by name.
@MainActor
struct LibrarySearchTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    @discardableResult
    private func add(_ context: ModelContext, _ title: String, author: String = "", feed: String? = nil) -> Podcast {
        let podcast = Podcast(feedURL: feed ?? "https://example.com/\(title)", title: title, author: author)
        context.insert(podcast)
        return podcast
    }

    /// The case the whole feature is named after: a members-only feed, added by
    /// URL, that Apple has never heard of.
    @Test("a podcast added by URL is findable by name")
    func findsCustomFeed() throws {
        let context = try makeContext()
        add(context, "United.no – medlemmer", feed: "https://united.no/members.rss")
        add(context, "Something else")

        let found = LibrarySearch.matches("medlemmer", in: [Podcast](context.fetchAll()))
        #expect(found.map(\.title) == ["United.no – medlemmer"])
    }

    @Test("matching ignores case")
    func foldsCase() throws {
        let context = try makeContext()
        add(context, "Henrettelsespodden")

        #expect(LibrarySearch.matches("HENRETTELSES", in: [Podcast](context.fetchAll())).count == 1)
    }

    /// The Nordic letters, which is why this does not just call `localizedStandardContains`.
    @Test("Nordic letters are searchable however they are typed")
    func foldsNordicLetters() throws {
        let context = try makeContext()
        add(context, "Søndagsprat")
        add(context, "Måltid")
        add(context, "Ærlig talt")

        let all = [Podcast](context.fetchAll())
        #expect(LibrarySearch.matches("sondag", in: all).map(\.title) == ["Søndagsprat"])
        #expect(LibrarySearch.matches("maltid", in: all).map(\.title) == ["Måltid"])
        #expect(LibrarySearch.matches("aerlig", in: all).map(\.title) == ["Ærlig talt"])

        // And the real spelling still works, which is the common case.
        #expect(LibrarySearch.matches("søndag", in: all).map(\.title) == ["Søndagsprat"])
        #expect(LibrarySearch.matches("ærlig", in: all).map(\.title) == ["Ærlig talt"])
    }

    @Test("the author is searched as well as the title")
    func matchesAuthor() throws {
        let context = try makeContext()
        add(context, "An unrelated name", author: "Bergens Tidende")

        let found = LibrarySearch.matches("bergens", in: [Podcast](context.fetchAll()))
        #expect(found.count == 1)
    }

    @Test("results come back in alphabetical order")
    func sortsByTitle() throws {
        let context = try makeContext()
        add(context, "Podcast Zulu")
        add(context, "Podcast Alfa")
        add(context, "Podcast Mike")

        let found = LibrarySearch.matches("podcast", in: [Podcast](context.fetchAll()))
        #expect(found.map(\.title) == ["Podcast Alfa", "Podcast Mike", "Podcast Zulu"])
    }

    @Test("an empty or blank query matches nothing")
    func blankMatchesNothing() throws {
        let context = try makeContext()
        add(context, "Anything")

        let all = [Podcast](context.fetchAll())
        #expect(LibrarySearch.matches("", in: all).isEmpty)
        #expect(LibrarySearch.matches("   ", in: all).isEmpty)
    }

    /// Surrounding whitespace comes free with a search field and should not stop a
    /// show being found.
    @Test("a query is trimmed before matching")
    func trimsQuery() throws {
        let context = try makeContext()
        add(context, "Henrettelsespodden")

        #expect(LibrarySearch.matches("  henrettelses ", in: [Podcast](context.fetchAll())).count == 1)
    }
}

private extension ModelContext {
    func fetchAll() -> [Podcast] {
        (try? fetch(FetchDescriptor<Podcast>())) ?? []
    }
}
