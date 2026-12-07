import Foundation
import SwiftData

/// One folder a smart-folder pass would create, and what would go in it.
struct SmartFolderPlan: Identifiable, Hashable {
    var category: String
    var podcasts: [Podcast]

    var id: String { category }
    var count: Int { podcasts.count }
}

/// Sorting a library into folders by what the shows say they are.
enum SmartFolders {
    /// What the pass would do, worked out without changing anything.
    static func plan(
        for podcasts: [Podcast],
        includingFoldered: Bool = false
    ) -> [SmartFolderPlan] {
        let candidates = podcasts.filter { podcast in
            guard includingFoldered || podcast.folder == nil else { return false }
            return !podcast.categories.isEmpty
        }

        let grouped = Dictionary(grouping: candidates) { podcast in
            podcast.categories[0].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return grouped
            .filter { !$0.key.isEmpty }
            .map { SmartFolderPlan(category: $0.key, podcasts: $0.value.sorted { $0.title < $1.title }) }
            // Largest first, so the ones worth having are read before the ones
            // holding two shows.
            .sorted { ($0.count, $1.category) > ($1.count, $0.category) }
    }

    /// Creates the chosen folders and moves their shows in.
    @MainActor
    static func apply(
        _ plans: [SmartFolderPlan],
        existing: [Folder],
        in context: ModelContext
    ) {
        var byName = Dictionary(existing.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var nextSortIndex = (existing.map(\.sortIndex).max() ?? -1) + 1

        // Created alphabetically, though nothing now reads the order back: the screens that list
        // folders sort by name themselves, which was the only fix that could reach folders made
        // before this.
        for plan in plans.sorted(by: { $0.category < $1.category }) {
            let folder: Folder
            if let match = byName[plan.category] {
                folder = match
            } else {
                folder = Folder(name: plan.category, sortIndex: nextSortIndex)
                nextSortIndex += 1
                context.insert(folder)
                byName[plan.category] = folder
            }

            for podcast in plan.podcasts {
                podcast.folder = folder
            }
        }

        try? context.save()
    }
}
