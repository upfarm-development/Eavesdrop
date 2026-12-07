import Foundation
import SwiftData
import Testing
@testable import Eavesdrop

/// Sorting a library into folders by category.
@MainActor
struct SmartFoldersTests {
    private func makeContext() throws -> ModelContext {
        let schema = Schema([Podcast.self, Episode.self, EpisodeState.self, Folder.self, Playlist.self, Bookmark.self, AppSettings.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(UUID().uuidString, schema: schema, isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    @discardableResult
    private func add(_ context: ModelContext, _ title: String, categories: [String], folder: Folder? = nil) -> Podcast {
        let podcast = Podcast(feedURL: "https://example.com/\(title)", title: title)
        podcast.categories = categories
        podcast.folder = folder
        context.insert(podcast)
        return podcast
    }

    @Test("groups by the first category, biggest first")
    func groupsByFirstCategory() throws {
        let context = try makeContext()
        add(context, "A", categories: ["True Crime"])
        add(context, "B", categories: ["True Crime", "History"])
        add(context, "C", categories: ["News"])
        try context.save()

        let plans = SmartFolders.plan(for: [Podcast](context.all()))
        #expect(plans.map(\.category) == ["True Crime", "News"])
        #expect(plans[0].count == 2)
        #expect(plans[1].count == 1)
    }

    /// Manual organisation wins unless asked otherwise.
    @Test("podcasts already in a folder are left alone by default")
    func skipsFolderedPodcasts() throws {
        let context = try makeContext()
        let existing = Folder(name: "Mine")
        context.insert(existing)
        add(context, "A", categories: ["News"], folder: existing)
        add(context, "B", categories: ["News"])
        try context.save()

        let all = [Podcast](context.all())
        #expect(SmartFolders.plan(for: all).first?.count == 1)
        #expect(SmartFolders.plan(for: all, includingFoldered: true).first?.count == 2)
    }

    @Test("podcasts with no category are not sorted anywhere")
    func ignoresUncategorised() throws {
        let context = try makeContext()
        add(context, "A", categories: [])
        add(context, "B", categories: [""])
        try context.save()

        #expect(SmartFolders.plan(for: [Podcast](context.all())).isEmpty)
    }

    /// Running it twice should not leave two folders called News.
    @Test("an existing folder of the same name is filled, not duplicated")
    func reusesExistingFolder() throws {
        let context = try makeContext()
        let existing = Folder(name: "News")
        context.insert(existing)
        add(context, "A", categories: ["News"])
        try context.save()

        let plans = SmartFolders.plan(for: [Podcast](context.all()))
        SmartFolders.apply(plans, existing: [existing], in: context)

        let folders = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
        #expect(folders.count == 1)
        #expect(folders.first?.podcasts.count == 1)
    }

    @Test("only the chosen folders are created")
    func appliesOnlyTheSelection() throws {
        let context = try makeContext()
        add(context, "A", categories: ["True Crime"])
        add(context, "B", categories: ["News"])
        try context.save()

        let plans = SmartFolders.plan(for: [Podcast](context.all()))
        let onlyNews = plans.filter { $0.category == "News" }
        SmartFolders.apply(onlyNews, existing: [], in: context)

        let folders = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
        #expect(folders.map(\.name) == ["News"])
    }

    /// The preview ranks by size, because that is the question there.
    @Test("created folders are ordered by name, not by size")
    func createdFoldersAreAlphabetical() throws {
        let context = try makeContext()

        let plans = [
            SmartFolderPlan(category: "Sport", podcasts: (1...5).map { Podcast(feedURL: "s\($0)", title: "S\($0)") }),
            SmartFolderPlan(category: "Arts", podcasts: [Podcast(feedURL: "a1", title: "A1")]),
            SmartFolderPlan(category: "News", podcasts: (1...3).map { Podcast(feedURL: "n\($0)", title: "N\($0)") })
        ]
        for plan in plans {
            for podcast in plan.podcasts { context.insert(podcast) }
        }

        SmartFolders.apply(plans, existing: [], in: context)

        let folders = try context.fetch(
            FetchDescriptor<Folder>(sortBy: [SortDescriptor(\Folder.sortIndex)])
        )
        #expect(folders.map(\.name) == ["Arts", "News", "Sport"])
    }
}

private extension ModelContext {
    func all() -> [Podcast] {
        (try? fetch(FetchDescriptor<Podcast>())) ?? []
    }
}
